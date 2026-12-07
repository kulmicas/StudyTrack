require "test_helper"
require_relative "../support/fake_agent_provider"

# Lessons from a real onboarding: re-sent courses duplicated deadlines, a big reply had no way to be
# undone at once, migrated history filled Today's card, and long pastes filled the chat.
class AgentCleanupTest < ActionDispatch::IntegrationTest
  include ActiveJob::TestHelper
  include FakeAgentProvider

  setup do
    @owner = User.create!(id: 1, timezone: "Europe/Helsinki",
      ai_provider: "openrouter", ai_model: "deepseek/deepseek-v4-flash", ai_api_key: "fake-key")
    @course = Ops::UpsertCourse.call(actor: "owner", name: "Math", color: "#638278")
    @date = StudyDay.new(@owner).date_at
  end

  test "a re-sent deadline updates instead of duplicating, and a duplicate is deleted only after confirmation" do
    deadline = { course_id: @course.id, title: "Problem set 3", due_on: (@date + 3).iso8601, kind: "submission" }
    first = Ops::UpsertCommitment.call(actor: "owner", course_id: @course.id, title: "Problem set 3", due_on: @date + 3)
    error = assert_raises(Ops::Command::Rejected) do
      Ops::UpsertCommitment.call(actor: "owner", course_id: @course.id, title: " problem  set 3 ", due_on: @date + 3)
    end
    assert_match(/already has “Problem set 3”.*commitment_id #{first.id}/, error.message)
    assert Ops::UpsertCommitment.call(actor: "owner", course_id: @course.id, title: "Problem set 3", due_on: @date + 10)

    turn = submit
    run_script([
      ->(_) { tool_call("upsert_commitment", deadline) },
      ->(payload) {
        assert_includes payload.fetch("messages").last.fetch("content"), "Update that commitment by ID"
        tool_call("request_commitment_delete", { commitment_id: first.id }, id: "call_delete")
      },
      ->(_) { text_reply("Confirm the delete.") }
    ])
    assert_equal 2, Commitment.count
    confirmation = turn.agent_confirmations.sole
    assert_raises(Ops::Command::Rejected) { Ops::DeleteCommitment.call(actor: turn.actor, commitment_id: first.id) }

    get agent_chat_path
    assert_select "button", "Delete commitment"
    assert_select "[role=group]", /Delete Problem set 3\?/
    post confirmation_agent_chat_path(confirmation), params: { decision: "confirm" }
    assert_not Commitment.exists?(first.id)
    event = Event.find_by!(op: "delete_commitment")
    assert_equal [ turn.actor, "Problem set 3", nil ], [ event.actor, event.before["title"], event.after ]

    post undo_agent_chat_path(event)
    assert Commitment.exists?(first.id)
  end

  test "a commitment with linked coursework can't be deleted" do
    commitment = Ops::UpsertCommitment.call(actor: "owner", course_id: @course.id, title: "Essay", due_on: @date + 3)
    Ops::UpsertList.call(actor: "owner", course_id: @course.id, name: "Essay steps",
      items: [ { label: "Draft", source: "owner", source_ref: "Draft", commitment_id: commitment.id } ])
    assert_raises(Ops::Command::Rejected) { Ops::DeleteCommitment.call(actor: "owner", commitment_id: commitment.id) }
    assert Commitment.exists?(commitment.id)
  end

  test "the owner archives a list: open items leave, finished ones keep their history" do
    list = Ops::UpsertList.call(actor: "owner", course_id: @course.id, name: "Reading",
      items: [ { label: "1.1" }, { label: "1.2" } ])
    Ops::MarkItems.call(actor: "owner", list_id: list.id, labels: [ "1.1" ], done_on: @date, today: @date)
    assert_raises(Ops::Command::Rejected) { Ops::ArchiveList.call(actor: "agent:test", list_id: list.id) }

    Ops::ArchiveList.call(actor: "owner", list_id: list.id)
    assert list.reload.archived_at
    assert_equal({ "1.1" => [ @date, nil ] }, list.items.where(archived_at: nil).to_h { |item| [ item.label, [ item.done_on, item.archived_at ] ] })
    assert_equal [ "List", "Item" ].sort, Event.where(op: "archive_list").distinct.pluck(:entity_type).sort
    assert_empty Item.open.where(list:)
  end

  test "undo all reverses a whole reply, chained edits included, in one step" do
    turn = submit
    run_script([
      ->(_) { tool_call("upsert_course", { name: "History" }) },
      ->(_) {
        course = Course.find_by!(name: "History")
        tool_call("upsert_commitment", { course_id: course.id, title: "Essay", due_on: (@date - 2).iso8601 })
      },
      ->(_) { tool_call("set_commitment_outcome", { commitment_id: Commitment.sole.id, outcome: "met" }) },
      ->(_) {
        tool_call("upsert_list", { course_id: Course.find_by!(name: "History").id, name: "Readings",
          items: [ { label: "Ch 1", source: "owner", source_ref: "Ch 1" }, { label: "Ch 2", source: "owner", source_ref: "Ch 2" } ] })
      },
      ->(_) { tool_call("mark_items", { list_id: List.find_by!(name: "Readings").id, labels: [ "Ch 1" ], done_on: @date.iso8601 }) },
      ->(_) { text_reply("All set.") }
    ])
    assert Course.exists?(name: "History")

    get agent_chat_path
    assert_select "button", /Undo all/

    post undo_turn_agent_chat_path(turn)
    assert_equal "Undid 7 changes.", flash[:notice]
    assert_not Course.exists?(name: "History")
    assert_empty Commitment.all
    assert_empty Item.all
    assert_equal [ "Loose" ], List.pluck(:name)

    post undo_turn_agent_chat_path(turn)
    assert_equal "Everything from this reply is already undone.", flash[:alert]
  end

  test "undo all changes nothing when the owner has edited one of its records since" do
    turn = submit
    run_script([
      ->(_) { tool_call("upsert_commitment", { course_id: @course.id, title: "Quiz", due_on: (@date + 1).iso8601 }) },
      ->(_) { tool_call("upsert_list", { course_id: @course.id, name: "Drills",
        items: [ { label: "D1", source: "owner", source_ref: "D1" } ] }, id: "call_list") },
      ->(_) { text_reply("Added.") }
    ])
    Ops::UpsertCommitment.call(actor: "owner", course_id: @course.id, commitment_id: Commitment.sole.id, title: "Quiz 1", due_on: @date + 1)

    post undo_turn_agent_chat_path(turn)
    assert flash[:alert].present?
    assert_equal "Quiz 1", Commitment.sole.title
    assert List.exists?(name: "Drills")
  end

  test "a long message is collapsed in the chat and a message at the limit with CRLF line breaks is accepted" do
    message = ([ "Course: Economics" ] + (1..60).map { |n| "- Section #{n}" }).join("\r\n")
    Ops::SubmitAgentTurn.call(actor: "owner", owner: @owner, message:, view_context: { view: "today" })
    get agent_chat_path
    assert_select "details[data-chat-long-message] summary", /Course: Economics.*Show all · #{AgentTurn.sole.message.length} characters/m
    assert_select "details[data-chat-long-message] > p", /Section 60/
    assert_select "textarea[maxlength]", count: 0
    assert_select "textarea[data-max-length='#{AgentTurn::MAX_MESSAGE_LENGTH}']"

    at_limit = ("x" * 99 + "\r\n") * (AgentTurn::MAX_MESSAGE_LENGTH / 100)
    turn = Ops::SubmitAgentTurn.call(actor: "owner", owner: @owner, message: at_limit, view_context: { view: "today" }, new_conversation: true)
    assert_equal AgentTurn::MAX_MESSAGE_LENGTH - 1, turn.message.length
  end

  test "Today leaves out deadlines entered today with their past outcome but keeps ones just resolved" do
    travel_to(3.days.ago) { Ops::UpsertCommitment.call(actor: "owner", course_id: @course.id, title: "Lab report", due_on: @date - 1) }
    Ops::SetCommitmentOutcome.call(actor: "owner", commitment_id: Commitment.find_by!(title: "Lab report").id, outcome: "met")
    migrated = Ops::UpsertCommitment.call(actor: "owner", course_id: @course.id, title: "Old quiz", due_on: @date - 10)
    Ops::SetCommitmentOutcome.call(actor: "owner", commitment_id: migrated.id, outcome: "met")

    get root_path
    assert_select ".commitments", /Lab report/
    assert_select ".commitments", text: /Old quiz/, count: 0
  end

  test "the assistant sees every deadline on record during onboarding and what Today shows as resolved" do
    resolved = Ops::UpsertCommitment.call(actor: "owner", course_id: @course.id, title: "Old quiz", due_on: @date - 10)
    Ops::SetCommitmentOutcome.call(actor: "owner", commitment_id: resolved.id, outcome: "met")
    Ops::UpsertList.call(actor: "owner", course_id: @course.id, name: "Reading", items: [
      { label: "1.1", source: "owner", source_ref: "1.1", due_on: @date - 2 },
      { label: "1.2", source: "owner", source_ref: "1.2", due_on: @date + 2 }
    ])
    context = Agent::ViewContext.new(@owner)

    assert_equal [ [ resolved.id, "met" ] ], context.onboarding[:commitments_on_record].map { |row| row.values_at("id", "outcome") }
    planning = context.planning
    assert_equal [ [ resolved.id, "met" ] ], planning[:resolved_today].map { |row| [ row["id"], row[:outcome] ] }
    assert_equal 1, planning[:lists].find { |list| list[:name] == "Reading" }[:past_due]
  end

  private
    def submit
      Ops::SubmitAgentTurn.call(actor: "owner", owner: @owner, message: "Tidy up my courses", view_context: { view: "today" })
    end

    def run_script(script)
      with_fake_provider(->(_payload, _headers) {
        refute_empty script, "Unexpected extra provider request"
        [ 200, script.shift.call(_payload) ]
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
