require "test_helper"
require_relative "../support/fake_agent_provider"

class ReplanTest < ActionDispatch::IntegrationTest
  include ActiveJob::TestHelper
  include FakeAgentProvider
  include ActionView::RecordIdentifier

  NOON = Time.utc(2026, 11, 29, 10) # 12:00 in Helsinki; the study day ends at 05:00

  setup do
    @owner = User.create!(id: 1, timezone: "Europe/Helsinki", rollover_hour: 5,
      ai_provider: "openrouter", ai_model: "deepseek/deepseek-v4-flash", ai_api_key: "fake-key")
    @math = Ops::UpsertCourse.call(actor: "owner", name: "Math", color: "#5b6fd6")
    @econ = Ops::UpsertCourse.call(actor: "owner", name: "Economics", color: "#e0803c")
    @today = Date.new(2026, 11, 29)
    @list = Ops::UpsertList.call(actor: "owner", course_id: @econ.id, name: "Textbook", display: "grid",
      items: [ { label: "7.3" }, { label: "7.4" }, { label: "7.5" } ])
    @done, @open = @list.items.where(label: %w[7.3 7.4]).order(:label).to_a
    Ops::ReplanDay.call(actor: "owner", study_date: @today, expected_revision: 0, operation_id: "initial", decision: "agree",
      item_ids: [ @done.id, @open.id ], entries: [ { course_id: @math.id, minutes: 30 }, { course_id: @econ.id, minutes: 60 } ])
    StudySession.create!(course: @math, started_at: Time.utc(2026, 11, 29, 9), ended_at: Time.utc(2026, 11, 29, 9, 40), source: "manual")
    travel_to(NOON) do
      Ops::MarkItems.call(actor: "owner", list_id: @list.id, labels: [ "7.3" ], done_on: @today, today: @today)
    end
  end

  test "the Re-plan dialog asks what changed and roughly how much time is left" do
    travel_to(NOON) do
      get root_path
      assert_select "#replan-dialog form[action='#{replan_agent_chat_path}']" do
        assert_select "input[type=checkbox][name='replan[reasons][]']", 4
        assert_select "label", /Low energy/
        assert_select "input[name='replan[note]'][placeholder]"
        # A rough amount, never an exact number; "Not sure" is the default.
        assert_select "input[type=number]", 0
        assert_select "input[type=radio][name='replan[time_left]']", 4
        assert_select "input[type=radio][name='replan[time_left]'][value=''][checked]"
        assert_select "label", /A couple of hours/
        assert_select "a[href='#{edit_day_plan_path(@today)}']", "Adjust by hand"
      end
    end
  end

  test "with the assistant off the dialog links to the manual editor and the server refuses" do
    @owner.update!(ai_provider: nil, ai_model: nil, ai_api_key: nil)
    travel_to(NOON) do
      get root_path
      assert_select "#replan-dialog form", 0
      assert_select "#replan-dialog a[href='#{edit_day_plan_path(@today)}']", /Adjust the rest of today/
      assert_select "#replan-dialog a[href='#{settings_path}']"
      assert_no_difference "AgentTurn.count" do
        post replan_agent_chat_path, params: { replan: { time_left: "hour" } }
      end
      assert_redirected_to root_path
      assert_match(/assistant is off/, flash[:alert])
    end
  end

  test "re-plan re-sizes the rest of today through ReplanDay, keeps finished work and can be undone" do
    travel_to(NOON) do
      assert_enqueued_jobs 1, only: AgentTurnJob do
        post replan_agent_chat_path, params: { replan: { reasons: [ "", "low_energy", "something_came_up" ], note: "Dentist at 15.",
          time_left: "hour" } }
      end
      turn = AgentTurn.sole
      assert_redirected_to agent_chat_path(view: "today", conversation_id: turn.agent_conversation_id)
      assert_equal "Re-plan the rest of today · about an hour left · Low energy, Something came up\n\nDentist at 15.", turn.message
      assert_equal({ "view" => "today", "mode" => "replan", "replan_date" => @today.iso8601, "time_left" => "About an hour",
        "reasons" => [ "Low energy", "Something came up" ], "note" => "Dentist at 15.", "today_revision" => 1 }, turn.view_context)

      get agent_chat_path(view: "today", conversation_id: turn.agent_conversation_id)
      assert_select "##{dom_id(turn)}[data-chat-active]", /Re-plan the rest of today/

      run_script([
        ->(payload) {
          system = payload.fetch("messages").first.fetch("content")
          assert_includes system, "Re-plan today"
          assert_includes system, "Never size the plan from past performance"
          assert_includes system, "no times of day"
          assert_includes system, "not an exact limit"
          assert_equal %w[get_planning_context replan_day], payload.fetch("tools").map { |tool| tool.dig("function", "name") }
          data = JSON.parse(payload.fetch("messages").last.fetch("content")[/\{.*\}/m]).fetch("rest_of_today")
          assert_equal [ "About an hour", [ "Low energy", "Something came up" ], "Dentist at 15.", 1 ],
            data.values_at("owner_time_left", "reasons", "note", "today_revision")
          math = data.fetch("courses").find { |row| row["course_id"] == @math.id }
          assert_equal [ 30, 40, 0 ], math.values_at("target_minutes", "recorded_minutes", "remaining_minutes")
          assert_equal [ @done.id ], data.fetch("finished_item_ids")
          tool_calls(
            # Below recorded time, tomorrow, and a dropped finished item are all refused.
            [ "replan_day", { study_date: @today.iso8601, operation_id: "too-low", expected_revision: 1,
              entries: [ { course_id: @math.id, minutes: 20 } ] } ],
            [ "replan_day", { study_date: (@today + 1).iso8601, operation_id: "tomorrow", expected_revision: 0,
              entries: [ { course_id: @math.id, minutes: 20 } ] } ],
            [ "replan_day", { study_date: @today.iso8601, operation_id: "drop-done", expected_revision: 1,
              entries: [], item_ids: [ @open.id ] } ]
          )
        },
        ->(payload) {
          results = payload.fetch("messages").last(3).map { |message| message.fetch("content") }
          assert_match(/40 min already recorded for Math/, results[0])
          assert_match(/only today/, results[1])
          assert_match(/finished items/, results[2])
          tool_calls([ "replan_day", { study_date: @today.iso8601, operation_id: "rest-of-today", expected_revision: 1, decision: "agree",
            entries: [ { course_id: @math.id, minutes: 40 }, { course_id: @econ.id, minutes: 45, nudge: "7.4 before the dentist" } ],
            item_ids: [ @done.id ] } ])
        },
        ->(_) { text_reply("45 min of Economics before the dentist; Math is done for today.") }
      ])
      assert turn.reload.completed?, turn.failure
      assert_equal [ 40, 45 ], Allocation.where(study_date: @today).order(:course_id).pluck(:minutes)
      assert_equal [ @done.id ], DayPlan.for_date(@today).items.ids
      assert_not Allocation.exists?(study_date: @today + 1)

      get agent_chat_path(view: "today")
      assert_select "##{dom_id(turn)}" do
        assert_select "p", /Math is done for today/
        assert_select "section", /Rest of today.*45 min left across 2 courses.*Math.*0 min left · 40 done.*Economics.*45 min left · 0 done/m
        assert_select "button[aria-label='Undo plan for today']"
      end

      event = Event.by_agent.find_by!(entity_type: "DayPlan")
      post undo_agent_chat_path(event), headers: { "Referer" => agent_chat_url(view: "today") }
      assert_redirected_to agent_chat_url(view: "today")
      assert_equal [ 30, 60 ], Allocation.where(study_date: @today).order(:course_id).pluck(:minutes)
      assert_equal [ @done.id, @open.id ].sort, DayPlan.for_date(@today).items.ids.sort
    end
  end

  test "the running timer's course stays in the plan" do
    travel_to(NOON) do
      Ops::StartTimer.call(actor: "owner", course_id: @econ.id)
      post replan_agent_chat_path, params: { replan: { time_left: "" } }
      run_script([
        ->(_) { tool_calls([ "replan_day", { study_date: @today.iso8601, operation_id: "drop-running", expected_revision: 1,
          entries: [ { course_id: @econ.id, minutes: nil } ] } ]) },
        ->(payload) {
          assert_match(/Economics/, payload.fetch("messages").last.fetch("content"))
          text_reply("Kept Economics; the timer is running.")
        }
      ])
      assert_equal 60, Allocation.find_by!(study_date: @today, course_id: @econ.id).minutes
    end
  end

  test "the request is validated before a turn starts" do
    travel_to(NOON) do
      assert_no_difference "AgentTurn.count" do
        post replan_agent_chat_path, params: { replan: { time_left: "all_night" } }
        assert_match(/Time left is not one of the choices/, flash[:alert])
        post replan_agent_chat_path, params: { replan: { time_left: "hour", reasons: [ "bored" ] } }
        assert_match(/Reasons/, flash[:alert])
        assert_redirected_to root_path
      end
      # "Not sure" is a valid answer: the assistant keeps roughly the planned remaining time.
      post replan_agent_chat_path, params: { replan: { time_left: "", reasons: [ "lost_time" ] } }
      assert_equal "Re-plan the rest of today · Lost time", AgentTurn.sole.message
      assert_nil AgentTurn.sole.view_context["time_left"]
    end
  end

  test "a follow-up on the check-in page can change tomorrow's plan" do
    travel_to(NOON + 8.hours) do
      Ops::SaveCheckIn.call(actor: "owner", study_date: @today, my_rating: 3, tomorrow_load: "medium")
      post agent_chat_path, params: { message: "Give Math 50 minutes tomorrow.", check_in_date: @today.iso8601 }
      run_script([
        ->(payload) {
          assert_includes payload.fetch("tools").map { |tool| tool.dig("function", "name") }, "replan_day"
          tool_calls([ "replan_day", { study_date: (@today + 1).iso8601, operation_id: "follow-up", expected_revision: 0,
            entries: [ { course_id: @math.id, minutes: 50 } ] } ])
        },
        ->(_) { text_reply("Math has 50 minutes tomorrow.") }
      ])
      assert_equal 50, Allocation.find_by!(study_date: @today + 1).minutes
      get check_in_path
      assert_select "##{dom_id(AgentTurn.sole)} li", /Provisional plan edited.*Math 0 → 50 min/
    end
  end

  private
    def run_script(script)
      with_fake_provider(->(payload, _headers) {
        refute_empty script, "Unexpected extra provider request"
        [ 200, script.shift.call(payload) ]
      }) { perform_enqueued_jobs(only: AgentTurnJob) }
      assert_empty script, "Unused provider requests"
    end

    def tool_calls(*calls)
      tools = calls.each_with_index.map do |(name, arguments), index|
        { index:, id: "call_#{index}", type: "function", function: { name:, arguments: arguments.to_json } }
      end
      [ chunk({ role: "assistant", tool_calls: tools }), chunk({}, finish: "tool_calls"), usage ]
    end

    def text_reply(text)
      [ chunk({ role: "assistant", content: text }), chunk({}, finish: "stop"), usage ]
    end

    def chunk(delta, finish: nil)
      { id: "fake", model: @owner.ai_model, choices: [ { index: 0, delta:, finish_reason: finish } ] }
    end

    def usage
      { id: "fake", model: @owner.ai_model, choices: [], usage: { prompt_tokens: 100, completion_tokens: 20, total_tokens: 120 } }
    end
end
