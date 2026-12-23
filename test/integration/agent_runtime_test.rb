require "test_helper"
require_relative "../support/fake_agent_provider"

class AgentRuntimeTest < ActionDispatch::IntegrationTest
  include ActiveJob::TestHelper
  include ActionCable::TestHelper
  include FakeAgentProvider

  setup do
    @owner = User.create!(id: 1, timezone: "Europe/Helsinki",
      ai_provider: "openrouter", ai_model: "deepseek/deepseek-v4-flash", ai_api_key: "fake-key")
    @course = Ops::UpsertCourse.call(actor: "owner", name: "Math", color: "#638278")
    @date = StudyDay.new(@owner).date_at
  end

  test "owner sends a turn, gets a streamed plan and can undo it after reconnecting" do
    Ops::UpsertExternalContextFeed.call(actor: "client:lms", name: "math", content: "Chapter 2 is available", ttl_seconds: 300)
    assert_enqueued_jobs 1, only: AgentTurnJob do
      post agent_chat_path, params: { message: "Give Math 45 minutes tomorrow", view: "course", entity_id: @course.id }
    end
    turn = AgentTurn.sole
    assert_redirected_to agent_chat_path(view: "course", entity_id: @course.id, conversation_id: turn.agent_conversation_id)
    assert turn.queued?

    arguments = { operation_id: SecureRandom.uuid, expected_revision: 0, study_date: (@date + 1).iso8601, entries: [ { course_id: @course.id, minutes: 45, nudge: "Try problem 4." } ] }
    script = [
      ->(payload) {
        message = payload.fetch("messages").last.fetch("content")
        assert_includes message, '"view":"course"'
        assert_includes message, '"content":"Chapter 2 is available"'
        assert_includes message, "</external_context_data>\n\nOwner message:\nGive Math 45 minutes tomorrow"
        assert_includes payload.fetch("tools").map { |tool| tool.dig("function", "name") }, "replan_day"
        tool_call("replan_day", arguments)
      },
      ->(payload) {
        assert_equal 45, Allocation.sole.minutes
        assert_equal "tool", payload.fetch("messages").last.fetch("role")
        text_reply("Saved ", "<b>45 minutes</b>.")
      }
    ]
    stream = Turbo::StreamsChannel.send(:stream_name_from, [ @owner, :chat ])
    today_stream = Turbo::StreamsChannel.send(:stream_name_from, [ @owner, :today ])
    messages = capture_broadcasts(stream) do
      assert_broadcasts(today_stream, 1) { run_script(script) }
    end
    target = %(target="#{ActionView::RecordIdentifier.dom_id(turn)}")
    assert messages.any? { |message| message.include?("Saved ") && message.include?(target) }
    event = Event.by_agent.find_by!(entity_type: "DayPlan")
    assert_equal "agent:deepseek/deepseek-v4-flash", event.actor
    assert_equal turn.id, event.agent_turn_id

    get agent_chat_path
    assert_select "#agent_history article", /Saved <b>45 minutes<\/b>/
    assert_select "#agent_history b", count: 0
    assert_select "ul[aria-label='Changes']", /45 min/
    assert_select "form[action=?]", undo_agent_chat_path(event) do
      assert_select "button[aria-label^='Undo: ']", "Undo"
    end
    assert_broadcasts(today_stream, 1) { post undo_agent_chat_path(event) }
    assert_redirected_to agent_chat_path(view: "today", conversation_id: turn.agent_conversation_id)
    assert_not Allocation.exists?
    reversal = event.reversal
    assert_equal "undo_agent_event", reversal.op
    assert_equal "owner", reversal.actor
    assert_equal 2, reversal.after.fetch("revision")

    assert_no_difference "Event.count" do
      post undo_agent_chat_path(event)
    end
    assert_redirected_to agent_chat_path(view: "today", conversation_id: turn.agent_conversation_id)
    assert flash[:alert].present?
  end

  test "the provider receives tool errors and the owner sees the final reply" do
    turn = submit
    arguments = { operation_id: SecureRandom.uuid, expected_revision: 0, study_date: @date.iso8601, entries: [ { course_id: @course.id, minutes: -2 } ] }
    run_script([
      ->(_) { tool_call("replan_day", arguments) },
      ->(payload) {
        result = payload.fetch("messages").last
        assert_equal "tool", result.fetch("role")
        assert_match(/minutes/i, result.fetch("content"))
        text_reply("Choose a positive allocation.")
      }
    ])
    assert turn.reload.completed?
    assert_not Allocation.exists?
    assert_not Event.by_agent.exists?
  end

  test "the runner persists an explicit failure when credentials are missing" do
    @owner.update!(ai_api_key: nil)
    turn = submit
    run_script([])
    assert turn.reload.failed?
    assert_includes turn.failure, "AI settings"
  end

  test "a provider failure after a tool write preserves the committed change and audit" do
    turn = submit
    arguments = { operation_id: "before-provider-failure", expected_revision: 0, study_date: @date.iso8601,
      entries: [ { course_id: @course.id, minutes: 45 } ] }
    script = [
      ->(_) { [ 200, tool_call("replan_day", arguments) ] },
      ->(payload) {
        assert_equal "tool", payload.fetch("messages").last.fetch("role")
        assert_equal 45, Allocation.sole.minutes
        [ 503, { error: { message: "provider unavailable" } } ]
      }
    ]
    with_fake_provider(->(payload, _) { script.shift.call(payload) }) do
      perform_enqueued_jobs(only: AgentTurnJob)
    end

    assert_empty script
    assert turn.reload.failed?
    assert_includes turn.failure, "The provider could not finish"
    assert_equal 45, Allocation.sole.minutes
    event = Event.find_by!(agent_turn: turn, entity_type: "DayPlan")
    assert_equal 1, event.after.fetch("revision")
    assert_equal 1, DayPlan.for_date(@date).revision

    get agent_chat_path(conversation_id: turn.agent_conversation_id)
    assert_select "#agent_history [role='alert']", /provider could not finish/
    assert_select "ul[aria-label='Changes']", /45 min/
  end

  test "the last model round does not execute tools" do
    turn = submit
    script = Array.new(Agent::Runner::ROUNDS) do |i|
      ->(_) { tool_call("upsert_course", { name: "Course #{i}", color: "#638278" }, id: "call_#{i}") }
    end
    run_script(script)
    assert turn.reload.failed?
    assert_match(/ran out of steps/, turn.failure)
    assert_equal Agent::Runner::ROUNDS - 1, Event.by_agent.where(entity_type: "Course").count
  end

  test "reported output usage caps subsequent requests and stops at the budget" do
    turn = submit
    run_script([
      ->(payload) {
        assert_equal Agent::Runner::OUTPUT_TOKENS, payload.fetch("max_tokens")
        tool_call("get_planning_context", {}, output: Agent::Runner::OUTPUT_TOKENS - 10)
      },
      ->(payload) {
        assert_equal 10, payload.fetch("max_tokens")
        text_reply("Partial", finish: "length", output: 10)
      }
    ])
    assert turn.reload.failed?
    assert_equal "Partial", turn.reply
    assert_match(/token limit/, turn.failure)
  end

  test "a stalled provider reaches the wall-clock limit without executing tools" do
    turn = submit
    runner_class = Class.new(Agent::Runner) do
      private
        def remaining_time = 0.2
    end
    with_fake_provider(->(_, _) { sleep 1 }) { runner_class.new(turn).call }

    assert turn.reload.failed?
    assert_match(/time limit/, turn.failure)
    assert_not Event.by_agent.exists?
  end

  test "the conversation preserves earlier dialogue with fresh view context on the next turn" do
    first = submit
    run_script([ ->(_) { text_reply("What time do you have?") } ])
    second = Ops::SubmitAgentTurn.call(actor: "owner", owner: @owner, message: "One hour", view_context: { view: "progress" })
    run_script([ ->(payload) {
      messages = payload.fetch("messages")
      assert_equal "What time do you have?", messages[-2].fetch("content")
      assert_includes messages.last.fetch("content"), '"view":"progress"'
      assert_includes messages.last.fetch("content"), "One hour"
      text_reply("Let's plan for that hour.")
    } ])

    assert_equal first.agent_conversation_id, second.agent_conversation_id
    assert second.reload.completed?
  end

  test "a long pasted message stays whole for the next turns, and what is cut says so" do
    paste = "Week plan. " * 1300 + "Final essay due 14 December."
    submit(paste)
    run_script([ ->(_) { text_reply("Got it.") } ])
    submit("When is the essay due?")
    run_script([ ->(payload) {
      assert(payload.fetch("messages").any? { |message| message["content"].to_s.include?("Final essay due 14 December.") })
      text_reply("14 December.")
    } ])
    submit(paste)
    run_script([ ->(_) { text_reply("Same as before.") } ])
    submit("Thanks")
    run_script([ ->(payload) {
      contents = payload.fetch("messages").map { |message| message["content"].to_s }
      assert_equal 1, contents.count { |content| content.include?("Final essay due 14 December.") }
      assert_equal 1, contents.count { |content| content.include?(Agent::Runner::HISTORY_CUT) }
      text_reply("Any time.")
    } ])
    assert AgentTurn.last.completed?
  end

  test "a reply that takes nearly all its allowed time is kept" do
    turn = submit
    run_script([ ->(_) {
      travel (Agent::Runner::WALL_SECONDS - 1).seconds
      text_reply("Slow but good.")
    } ])
    assert turn.reload.completed?
    assert_equal "Slow but good.", turn.reply
  end

  test "an expired run is replaced and a duplicate job cannot execute a completed turn" do
    turn = submit
    assert_raises(Ops::Command::Rejected) { submit }
    turn.update!(status: :running, started_at: AgentTurn::RUN_WINDOW.ago - 1.second)
    replacement = submit
    run_script([ ->(_) { text_reply("Ready.") } ])
    assert turn.reload.failed?
    assert replacement.reload.completed?

    with_fake_provider(->(*) { flunk "Duplicate job requested the provider" }) do
      AgentTurnJob.perform_now(replacement.id)
    end
  end

  test "a course archive waits for explicit owner confirmation and can be undone" do
    turn = submit
    run_script([
      ->(_) { tool_call("request_course_archive", { course_id: @course.id }) },
      ->(_) { text_reply("Please confirm the archive.") }
    ])
    confirmation = turn.agent_confirmations.sole
    assert_nil @course.reload.archived_at
    assert_not Event.by_agent.exists?
    get agent_chat_path
    assert_select "button", "Archive course"
    today_stream = Turbo::StreamsChannel.send(:stream_name_from, [ @owner, :today ])
    assert_broadcasts today_stream, 1 do
      post confirmation_agent_chat_path(confirmation), params: { decision: "approve" }
    end
    assert confirmation.reload.confirmed?
    assert @course.reload.archived_at
    event = Event.by_agent.sole

    post undo_agent_chat_path(event)
    assert_nil @course.reload.archived_at
    assert event.reversal
  end

  test "the assistant saves the owner's weekly hours, sees what is left and can clear them" do
    turn = submit
    run_script([
      ->(_) { tool_call("upsert_course", { course_id: @course.id, weekly_minutes: 240 }) },
      ->(_) { tool_call("upsert_course", { course_id: @course.id, brief_md: "Proofs." }, id: "call_brief") },
      ->(_) { text_reply("Four hours a week.") }
    ])
    assert_equal 240, @course.reload.weekly_minutes
    target = Agent::ViewContext.new(turn.user).resolve(view: "course", entity_id: @course.id)[:course][:weekly_target]
    assert_equal [ 240, 240 ], target.values_at(:minutes, :left_minutes)

    submit
    run_script([
      ->(_) { tool_call("upsert_course", { course_id: @course.id, weekly_minutes: nil }) },
      ->(_) { text_reply("Cleared.") }
    ])
    assert_nil @course.reload.weekly_minutes
  end

  test "undo and confirmation reject changes to records the owner has since edited" do
    turn = submit
    run_script([
      ->(_) { tool_call("upsert_course", { course_id: @course.id, name: "Calculus" }) },
      ->(_) { tool_call("request_course_archive", { course_id: @course.id }, id: "call_archive") },
      ->(_) { text_reply("Please choose whether to archive.") }
    ])
    Ops::UpsertCourse.call(actor: "owner", course_id: @course.id, name: "Algebra")
    post confirmation_agent_chat_path(turn.agent_confirmations.sole), params: { decision: "approve" }
    assert_redirected_to agent_chat_path(view: "today", conversation_id: turn.agent_conversation_id)
    follow_redirect!
    assert_select "[role=alert]"
    post undo_agent_chat_path(Event.by_agent.sole)
    assert_redirected_to agent_chat_path(view: "today", conversation_id: turn.agent_conversation_id)
    assert flash[:alert].present?
    assert_equal "Algebra", @course.reload.name
    assert_nil @course.archived_at
  end

  test "undo rejects later owner edits even after the same allocation values return" do
    entry = { course_id: @course.id, minutes: 30, nudge: "Read chapter two" }
    Ops::ReplanDay.call(actor: "agent:test", study_date: @date, expected_revision: 0, operation_id: "initial", entries: [ entry ])
    event = Event.by_agent.find_by!(entity_type: "DayPlan")
    Ops::ReplanDay.call(actor: "owner", study_date: @date, expected_revision: 1, operation_id: "change", entries: [ entry.merge(minutes: 50) ])
    Ops::ReplanDay.call(actor: "owner", study_date: @date, expected_revision: 2, operation_id: "restore-value", entries: [ entry ])
    assert_raises(Ops::Command::Rejected) { Ops::UndoAgentEvent.call(actor: "owner", event_id: event.id) }
    assert_equal 30, Allocation.sole.minutes
  end

  test "removing and zeroing flexible allocations is reversible without approval" do
    other = Ops::UpsertCourse.call(actor: "owner", name: "Chemistry", color: "#638278")
    Ops::ReplanDay.call(actor: "owner", study_date: @date, decision: "agree", operation_id: "baseline", expected_revision: 0,
      entries: [ { course_id: @course.id, minutes: 25 }, { course_id: other.id, minutes: 30 } ])
    turn = submit
    run_script([
      ->(_) { tool_call("replan_day", { study_date: @date.iso8601, operation_id: "clear-flex", expected_revision: 1, entries: [
        { course_id: @course.id, minutes: nil }, { course_id: other.id, minutes: 0 }
      ] }) },
      ->(payload) {
        result = JSON.parse(payload.fetch("messages").last.fetch("content"))
        assert_equal [ [ other.id, 0 ] ], result.fetch("allocations").map { |row| row.values_at("course_id", "minutes") }
        assert_equal [ -25, -30 ], result.fetch("remaining").pluck("change")
        text_reply("Today is lighter.")
      }
    ])
    assert_empty turn.agent_confirmations
    assert_equal [ [ other.id, 0 ] ], Allocation.pluck(:course_id, :minutes)
    Ops::UndoAgentEvent.call(actor: "owner", event_id: Event.by_agent.find_by!(entity_type: "DayPlan").id)
    assert_equal [ 25, 30 ], Allocation.order(:course_id).pluck(:minutes)
  end

  test "the agent has no session annotation tool" do
    day = StudyDay.new(@owner)
    start = day.boundary(@date - 1)
    session = StudySession.create!(course: @course, source: "manual", started_at: start, ended_at: start + 1.hour, note: "Original")
    submit
    run_script([
      ->(_) { tool_call("annotate_session", { session_id: session.id, note: "Overwrite history" }) },
      ->(payload) {
        assert_match(/no tool named/, payload.fetch("messages").last.fetch("content"))
        text_reply("This session is outside today.")
      }
    ])
    assert_equal "Original", session.reload.note
    assert_not Event.by_agent.exists?
  end

  test "older turns are reachable without replacing the latest transcript" do
    conversation = AgentConversation.create!(user: @owner)
    turns = 22.times.map { |i| conversation.agent_turns.create!(message: "Turn #{i}", reply: "Reply #{i}", status: :completed) }
    get agent_chat_path(view: "progress")
    assert_select "#agent_history article", count: 20
    assert_select "#agent_history a[href=?]", agent_chat_path(view: "progress", conversation_id: conversation.id, before_turn: turns[2].id)
    get agent_chat_path(view: "progress", conversation_id: conversation.id, before_turn: turns[2].id)
    assert_select "#agent_older_history article", count: 2
    assert_select "#agent_older_history article", /Turn 0/
    assert_select "#agent_older_history a[href=?]", agent_chat_path(view: "progress", conversation_id: conversation.id)
  end

  test "a queued turn explains that the model changed" do
    turn = submit
    @owner.update!(ai_model: "openai/gpt-5-mini")
    run_script([])
    assert turn.reload.failed?
    assert_match(/model changed.*send/i, turn.failure)
  end

  test "capability overrides route Re-plan to Fast model, onboarding to Course setup model, and log AI usage" do
    @owner.update!(ai_model: "z-ai/glm-5.3", ai_replan_model: "openai/gpt-5-mini", ai_setup_model: "anthropic/claude-sonnet-5.5")
    travel_to(@date.in_time_zone(@owner.timezone).noon) do
      post check_in_agent_chat_path, params: { check_in: { my_rating: "4", tomorrow_load: "medium" } }
      assert_redirected_to check_in_path
      turn = AgentTurn.last
      assert_equal "z-ai/glm-5.3", turn.model
      run_script([ ->(payload) {
        assert_equal turn.model, payload.fetch("model")
        text_reply("Review finished.")
      } ])
      assert turn.reload.completed?
      assert AiUsage.exists?(kind: "check_in", model: "z-ai/glm-5.3")

      post onboarding_agent_chat_path, params: { message: "Linear Algebra weekly sets on Friday." }
      assert_redirected_to onboarding_path
      turn = AgentTurn.last
      assert_equal "anthropic/claude-sonnet-5.5", turn.model
      run_script([ ->(payload) {
        assert_equal "anthropic/claude-sonnet-5.5", payload.fetch("model")
        text_reply("Course setup noted.")
      } ])
      assert turn.reload.completed?
      assert AiUsage.exists?(kind: "onboarding", model: "anthropic/claude-sonnet-5.5")

      post replan_agent_chat_path, params: { replan: { time_left: "hour" } }
      turn = AgentTurn.last
      assert_redirected_to agent_chat_path(view: "today", conversation_id: turn.agent_conversation_id)
      assert_equal "openai/gpt-5-mini", turn.model
      @owner.update!(ai_model: "deepseek/deepseek-v4-flash")
      run_script([ ->(payload) {
        assert_equal turn.model, payload.fetch("model")
        text_reply("Re-plan finished.")
      } ])
      assert turn.reload.completed?

      turn = submit
      assert_equal "deepseek/deepseek-v4-flash", turn.model
      @owner.update!(ai_replan_model: nil)
      run_script([ ->(payload) {
        assert_equal turn.model, payload.fetch("model")
        text_reply("Chat finished.")
      } ])
      assert turn.reload.completed?

      post replan_agent_chat_path, params: { replan: { time_left: "hour" } }
      assert_equal "deepseek/deepseek-v4-flash", AgentTurn.last.model
    end
  end

  test "sidebar Ask StudyTrack button starts a fresh conversation thread" do
    get root_path
    assert_response :ok
    assert_select "a[href=?]", agent_chat_path(new: 1), text: /Ask StudyTrack/
  end

  test "undoing a new course also reverts its automatically created empty list" do
    turn = submit
    run_script([
      ->(_) { tool_call("upsert_course", { name: "Calculus", color: "#638278" }) },
      ->(_) { text_reply("Created Calculus.") }
    ])
    course = Course.find_by!(name: "Calculus")
    list = course.lists.sole
    event = Event.by_agent.find_by!(agent_turn: turn, entity_type: "Course")
    list_event = Event.by_agent.find_by!(agent_turn: turn, entity_type: "List")
    Ops::UndoAgentEvent.call(actor: "owner", event_id: event.id)
    assert_not Course.exists?(course.id)
    assert_not List.exists?(list.id)
    assert event.reversal
    assert list_event.reversal
  end

  test "coursework tools save sourced items, plans, completion, and commitments through the audited operations" do
    submit
    run_script([
      ->(_) { tool_call("upsert_course", { course_id: @course.id, brief_md: "Practice proofs." }) },
      ->(_) { tool_call("upsert_list", { course_id: @course.id, name: "Problem sets", display: "checklist",
        items: [ { label: "Proof one", due_on: (@date + 2).iso8601, source: "material", source_ref: "Set 1, Q1" },
          { label: "Proof two", source: "material", source_ref: "Set 1, Q2" } ] }, id: "create_list") },
      ->(_) { tool_call("upsert_commitment", { course_id: @course.id, title: "Proof deadline", due_on: (@date + 3).iso8601 }, id: "commitment") },
      ->(_) { text_reply("Saved the first two proofs and the deadline.") }
    ])
    assert_equal "Practice proofs.", @course.reload.brief_md
    list = @course.lists.find_by!(name: "Problem sets")
    item = list.items.find_by!(label: "Proof one")
    commitment = Commitment.sole

    submit
    run_script([
      ->(_) { tool_call("replan_day", { study_date: @date.iso8601, operation_id: "select-proof", expected_revision: 0, entries: [], item_ids: [ item.id ] }) },
      ->(_) { tool_call("mark_items", { list_id: list.id, labels: [ "Proof two" ], done_on: @date.iso8601 }, id: "complete") },
      ->(_) { text_reply("Saved your study progress.") }
    ])
    assert_equal @date, item.reload.planned_on
    assert_nil item.done_on
    assert_equal @date, list.items.find_by!(label: "Proof two").done_on
    assert_empty item.progress_marks

    turn = submit
    run_script([
      ->(_) { tool_call("get_planning_context", { course_id: @course.id }) },
      ->(payload) {
        projection = JSON.parse(payload.fetch("messages").last.fetch("content"))
        assert_equal [ item.label ], projection.fetch("planned_items").pluck("label")
        assert_equal 1, projection.fetch("lists").find { |facts| facts["id"] == list.id }.fetch("done")
        assert_equal [ commitment.title ], projection.fetch("commitments").pluck("title")
        tool_call("set_commitment_outcome", { commitment_id: commitment.id, outcome: "dropped" }, id: "drop")
      },
      ->(_) { text_reply("Please confirm the drop.") }
    ])
    assert_nil commitment.reload.outcome
    get agent_chat_path
    assert_select "[role=group] button", "Drop commitment"
    post confirmation_agent_chat_path(turn.agent_confirmations.sole), params: { decision: "confirm" }
    assert_equal "dropped", commitment.reload.outcome
    event = Event.by_agent.where(entity_type: "Commitment").last
    assert_equal turn.id, event.agent_turn_id
    post undo_agent_chat_path(event)
    assert_nil commitment.reload.outcome
  end

  test "conversations stay separated by flow and new chat starts a clean thread" do
    post onboarding_agent_chat_path, params: { message: "Setting up Biology" }
    onboarding_turn = AgentTurn.last
    assert_equal "onboarding", onboarding_turn.agent_conversation.kind

    post replan_agent_chat_path, params: { replan: { time_left: "hour" } }
    replan_turn = AgentTurn.last
    assert_equal "replan", replan_turn.agent_conversation.kind
    assert_not_equal onboarding_turn.agent_conversation_id, replan_turn.agent_conversation_id

    get agent_chat_path(conversation_id: replan_turn.agent_conversation_id)
    assert_response :success
    assert_select "##{dom_id(replan_turn)}"
    assert_select "##{dom_id(onboarding_turn)}", count: 0
    assert_select "details ul[aria-label='Recent threads'] a", count: 2

    get agent_chat_path(new: 1)
    assert_response :success
    assert_select "article[data-chat-turn]", count: 0

    post agent_chat_path, params: { message: "Fresh question", new_conversation: "1", view: "today" }
    chat_turn = AgentTurn.last
    assert_equal "chat", chat_turn.agent_conversation.kind
    assert_not_equal replan_turn.agent_conversation_id, chat_turn.agent_conversation_id
  end

  test "multiple changes collapse into a plain-English summary and hide Loose" do
    turn = submit
    run_script([
      ->(_) { tool_call("upsert_course", { name: "Physics" }) },
      ->(payload) {
        id = JSON.parse(payload.fetch("messages").last.fetch("content")).fetch("id")
        tool_call("upsert_commitment", { course_id: id, title: "Midterm", due_on: (@date + 7).iso8601 })
      },
      ->(_) {
        id = Course.find_by!(name: "Physics").id
        tool_call("upsert_list", { course_id: id, name: "Labs", display: "checklist" }, id: "call_list")
      },
      ->(_) { text_reply("Set up Physics.") }
    ])

    get agent_chat_path(conversation_id: turn.agent_conversation_id)
    assert_response :success
    assert_select "details summary", /3 changes saved/
    assert_select "details summary", /1 course · 1 deadline · 1 list/
    assert_select "details ul[aria-label='Changes'] li", count: 3
    assert_select "details ul[aria-label='Changes']", /Added course/
    assert_select "details ul[aria-label='Changes']", /Added deadline/
    assert_select "details ul[aria-label='Changes']", /Added list/
    refute_includes response.body, "Upsert"
    refute_includes response.body, "Loose"
  end

  private
    def submit(message = "Can you help with my plan?")
      Ops::SubmitAgentTurn.call(actor: "owner", owner: @owner, message:, view_context: { view: "today" })
    end

    def run_script(script)
      with_fake_provider(->(payload, headers) {
        assert_equal "Bearer fake-key", headers.fetch("Authorization")
        refute_empty script, "Unexpected extra provider request"
        [ 200, script.shift.call(payload) ]
      }) { perform_enqueued_jobs(only: AgentTurnJob) }
      assert_empty script, "Unused provider requests"
    end

    def tool_call(name, arguments, id: "call_1", output: 15)
      tool = { index: 0, id:, type: "function", function: { name:, arguments: arguments.to_json } }
      [ chunk({ role: "assistant", tool_calls: [ tool ] }), chunk({}, finish: "tool_calls"), usage(output) ]
    end

    def text_reply(*pieces, finish: "stop", output: 16)
      pieces.map { |piece| chunk({ role: "assistant", content: piece }) } << chunk({}, finish:) << usage(output)
    end

    def chunk(delta, finish: nil)
      { id: "fake-response", model: @owner.ai_model, choices: [ { index: 0, delta:, finish_reason: finish } ] }
    end

    def usage(output)
      { id: "fake-response", model: @owner.ai_model, choices: [],
        usage: { prompt_tokens: 100, completion_tokens: output, total_tokens: 100 + output } }
    end
end
