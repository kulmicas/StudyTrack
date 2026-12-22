require "test_helper"
require "turbo/broadcastable/test_helper"

class TodayTest < ActionDispatch::IntegrationTest
  include Turbo::Broadcastable::TestHelper

  setup do
    @now = Time.utc(2026, 11, 29, 8)
    @owner = Ops::SetupOwner.call(actor: "owner",
      owner_attributes: { timezone: "Etc/UTC" },
      courses: [ { name: "Math", color: "#638278" }, { name: "Physics", color: "#334499" } ])
    @math = Course.find_by!(name: "Math")
    @physics = Course.find_by!(name: "Physics")
  end

  test "today and tomorrow plans can be changed independently" do
    travel_to(@now) do
      today = @now.to_date
      tomorrow = today + 1
      get edit_day_plan_path(tomorrow)
      assert_response :success
      assert_select "h1", /Plan for Monday/

      patch day_plan_path(tomorrow), params: { expected_revision: 0, operation_id: SecureRandom.uuid, allocations: [
        { course_id: @math.id, minutes: "45", nudge: "Review" }, { course_id: @physics.id, minutes: "" }
      ] }
      assert_redirected_to root_path
      follow_redirect!
      assert_select "p", "No time allocated for today."

      patch day_plan_path(today), params: { expected_revision: 0, operation_id: SecureRandom.uuid, allocations: [ { course_id: @physics.id, minutes: "0", nudge: "Read" } ] }
      assert_redirected_to root_path
      follow_redirect!
      assert_select ".allocations > li", count: 1
      assert_select ".allocations h3", "Physics"
      assert_select 'select[name="course_id"] option', text: "Math"
      assert_equal 45, Allocation.find_by!(course: @math, study_date: tomorrow).minutes
    end
  end

  test "a course a re-plan dropped to 0 leaves today's focus unless it has work or recorded time" do
    travel_to(@now) do
      work = Ops::UpsertList.call(actor: "owner", course_id: @physics.id, name: "Labs", items: [ { label: "Lab 1" } ]).items.sole
      replan = ->(revision, items) { Ops::ReplanDay.call(actor: "owner", study_date: @now.to_date, operation_id: "drop-#{revision}",
        expected_revision: revision, entries: [ { course_id: @math.id, minutes: 30 }, { course_id: @physics.id, minutes: 0 } ], item_ids: items) }
      replan.call(0, [])
      get root_path
      assert_equal [ "Math" ], css_select(".allocations h3").map { |row| row.text.strip }

      replan.call(1, [ work.id ])
      get root_path
      assert_equal %w[Math Physics], css_select(".allocations h3").map { |row| row.text.strip }.sort
      assert_select ".planned-items", /Lab 1/

      replan.call(2, [])
      StudySession.create!(course: @physics, started_at: @now - 20.minutes, ended_at: @now - 5.minutes, source: "manual")
      get root_path
      assert_select ".allocations > li", /Physics.*studied, not in the plan/m
    end
  end

  test "timer actions broadcast and the log can be edited or deleted" do
    travel_to(@now) do
      streams = capture_turbo_stream_broadcasts([ @owner, :today ]) do
        post timers_path, params: { course_id: @math.id, started_at: "2000-01-01T00:00:00Z" }
      end
      assert_equal [ "refresh" ], streams.map { |stream| stream["action"] }
      assert_redirected_to root_path
      follow_redirect!
      assert_select '[role="timer"]', "00:00"
      assert_select "button", "Stop"
    end

    study_session = StudySession.sole
    assert_equal @now, study_session.started_at

    travel_to(@now + 25.minutes) do
      streams = capture_turbo_stream_broadcasts([ @owner, :today ]) do
        delete timer_path(study_session)
      end
      assert_equal [ "refresh" ], streams.map { |stream| stream["action"] }
      follow_redirect!
      assert_select '[role="timer"]', count: 0
      assert_select ".sessions", /00:25:00/
      get edit_study_session_path(study_session)
      assert_response :success

      assert_select 'input[type="datetime-local"][name="study_session[started_at]"][value="2026-11-29T08:00"]'
      patch study_session_path(study_session), params: { study_session: {
        course_id: @physics.id, started_at: "2026-11-29T08:00", ended_at: "2026-11-29T08:20", note: "Corrected"
      } }
      assert_redirected_to root_path
      follow_redirect!
      assert_select ".sessions", /Physics.*00:20:00.*Corrected/
      assert_equal [ @now, @now + 20.minutes ], study_session.reload.values_at(:started_at, :ended_at)

      # ISO 8601 with an explicit offset is still accepted.
      patch study_session_path(study_session), params: { study_session: {
        course_id: @physics.id, started_at: @now.iso8601, ended_at: (@now + 15.minutes).iso8601, note: "Corrected"
      } }
      assert_redirected_to root_path
      assert_equal @now + 15.minutes, study_session.reload.ended_at

      patch study_session_path(study_session), params: { study_session: {
        course_id: @math.id, started_at: "2026-02-31T08:00", ended_at: "2026-11-29T08:20", note: "Keep this note"
      } }
      assert_response :unprocessable_entity
      assert_select 'main#main [role="alert"]', /valid start and end time/
      assert_select "select[name='study_session[course_id]'] option[value='#{@math.id}'][selected]"
      assert_select 'input[name="study_session[ended_at]"][value="2026-11-29T08:20"]'
      assert_select 'textarea[name="study_session[note]"]', "Keep this note"

      delete study_session_path(study_session)
      assert_redirected_to root_path
      follow_redirect!
      assert_select "p", "No sessions yet today."
    end
  end

  test "a retried start submission keeps one running timer and one audit event" do
    travel_to(@now) do
      post timers_path, params: { course_id: @math.id }
      timer = StudySession.running.sole

      assert_no_difference "Event.count" do
        post timers_path, params: { course_id: @physics.id }
      end

      assert_redirected_to root_path
      assert_equal "A timer is already running.", flash[:alert]
      assert_equal [ timer.id ], StudySession.running.pluck(:id)
      assert_equal @math.id, timer.reload.course_id
      assert_equal @now, timer.started_at
      assert_equal 1, Event.where(op: "start_timer", entity_id: timer.id).count
    end
  end

  test "a retried stop submission keeps the first stop time and one audit event" do
    timer = nil
    travel_to(@now) do
      post timers_path, params: { course_id: @math.id }
      timer = StudySession.running.sole
    end

    travel_to(@now + 25.minutes) do
      delete timer_path(timer)
      assert_redirected_to root_path
    end
    stopped_at = timer.reload.ended_at
    assert_equal @now + 25.minutes, stopped_at

    travel_to(@now + 40.minutes) do
      assert_no_difference "Event.count" do
        delete timer_path(timer)
      end
      assert_redirected_to root_path
      assert_equal "This timer is no longer running.", flash[:alert]
    end

    assert_equal stopped_at, timer.reload.ended_at
    assert_equal 1, Event.where(op: "stop_timer", entity_id: timer.id).count
    assert_empty StudySession.running
  end

  test "the dashboard shows the ring, focus bars, rhythm, self-evaluations and coming up from real data" do
    travel_to(@now) do
      today = @now.to_date
      Ops::ReplanDay.call(actor: "owner", study_date: today, expected_revision: 0, operation_id: SecureRandom.uuid,
        entries: [ { course_id: @math.id, minutes: 60 }, { course_id: @physics.id, minutes: 30, nudge: "Ch. 4" } ])
      StudySession.create!(course: @math, started_at: @now - 75.minutes, ended_at: @now - 30.minutes, source: "manual")
      StudySession.create!(course: @physics, started_at: @now - 1.day, ended_at: @now - 1.day + 20.minutes, source: "manual")
      Ops::SaveCheckIn.call(actor: "owner", study_date: today - 1, my_rating: 4, tomorrow_load: "medium")
      Ops::SaveCheckIn.call(actor: "owner", study_date: today - 3, my_rating: 2, tomorrow_load: "light")
      Ops::UpsertCommitment.call(actor: "owner", course_id: @math.id, title: "PS3", due_on: today - 2, kind: "submission")
      Ops::UpsertCommitment.call(actor: "owner", course_id: @physics.id, title: "Lab 5", due_on: today + 2)

      get root_path
      assert_response :success

      assert_select "[data-status-rule=due_soon]", /Lab 5/
      assert_select "svg[role=img][aria-label*='Math 45 min of 1 h']"
      assert_select "svg[role=img] circle[stroke-linecap=round].stroke-muted", count: 2
      assert_select ".allocations > li", count: 2
      assert_select ".allocations > li", text: %r{Math.*45m / 1h}m
      assert_select ".allocations > li", text: %r{Physics.*0m / 30m.*Time only\z}m

      assert_select "#study-rhythm"
      assert_select "section[aria-labelledby=study-rhythm]", /1 h 5 min across 2 study days/
      assert_select "section[aria-labelledby=study-rhythm] li .sr-only", /today.*Math 45 min/m

      assert_select "section[aria-labelledby=self-evaluations] li", count: 7
      assert_select "section[aria-labelledby=self-evaluations] li .sr-only", /4 out of 5/
      assert_select "section[aria-labelledby=self-evaluations] li .sr-only", /not evaluated yet/
      assert_select "section[aria-labelledby=self-evaluations] p", /3\.0/

      assert_select ".commitments li", text: /Needs an answer.*Did you hand in PS3\?/m
      assert_select ".commitments li form[action='#{commitment_outcome_path(Commitment.find_by!(title: "PS3"))}'] button", count: 2
      assert_select ".commitments li", text: /Lab 5.*Physics.*2 days/m

      slot = CoursePalette.new.slot(@math)
      assert_select "[data-shell-sidebar] a[href='#{course_path(@math)}'] .bg-course-#{slot}"
      assert_select ".allocations li[data-course-id='#{@math.id}'] .bg-course-#{slot}"

      assert_select "section[aria-labelledby=what-now] button", /Choose for me/
      assert_select "section[aria-labelledby=self-evaluations] a[href='#{check_in_path}']", /Reflect on today/
      assert_select "a[href='#{check_in_path}']", /Evening check-in/
    end
  end

  test "plan editor offers an inline agentic adjustment form when the assistant is ready" do
    @owner.update!(ai_provider: "openrouter", ai_model: "deepseek/deepseek-v4-flash", ai_api_key: "fake-key")
    travel_to(@now) do
      today = @now.to_date
      get edit_day_plan_path(today)
      assert_response :success
      assert_select "h2#plan-assistant", "Adjust with StudyTrack"
      assert_select "input#plan-agent-message[name=message]"

      post agent_chat_path, params: { view: "today", plan_date: today.iso8601, new_conversation: "1",
        message: "Make today lighter, around 60 minutes total" }
      turn = AgentTurn.last
      assert_redirected_to agent_chat_path(view: "today", conversation_id: turn.agent_conversation_id)
      assert_equal today.iso8601, turn.view_context["plan_date"]
      assert_includes turn.message, "Make today lighter, around 60 minutes total"
    end
  end

  test "today groups only selected items with the same list and chapter and counts completion live" do
    travel_to(@now) do
      today = @now.to_date
      textbook = Ops::UpsertList.call(actor: "owner", course_id: @math.id, name: "Textbook", items: [
        { label: "9.3", group_label: "Chapter 9" }, { label: "9.4", group_label: "Chapter 9" },
        { label: "9.5", group_label: "Chapter 9" }, { label: "10.1", group_label: "Chapter 10" },
        { label: "Appendix" }, { label: "Glossary", group_label: "   " }
      ])
      workbook = Ops::UpsertList.call(actor: "owner", course_id: @math.id, name: "Workbook", items: [
        { label: "Exercise 1", group_label: "Chapter 9" }, { label: "Exercise 2", group_label: "Chapter 9" }
      ])
      physics = Ops::UpsertList.call(actor: "owner", course_id: @physics.id, name: "Textbook",
        items: [ { label: "Lab 1", group_label: "Chapter 9" } ]).items.sole
      unselected = textbook.items.find_by!(label: "9.4")
      selected = textbook.items.where.not(id: unselected.id).to_a + workbook.items.to_a + [ physics ]
      plan = DayPlan.for_date(today)
      Ops::ReplanDay.call(actor: "owner", study_date: today, expected_revision: 0, operation_id: "chapter-selection",
        entries: [ { course_id: @math.id, minutes: 60 } ], item_ids: selected.map(&:id))
      Ops::ReplanDay.call(actor: "owner", study_date: today + 1, expected_revision: 0, operation_id: "other-day-selection",
        entries: [], item_ids: [ unselected.id ])
      first_section = textbook.items.find_by!(label: "9.3")
      last_section = textbook.items.find_by!(label: "9.5")
      Ops::MarkItems.call(actor: "owner", item_id: first_section.id, done: true, today:)

      get root_path
      assert_response :success
      assert_select ".allocations .planned-items input[type=checkbox]", count: selected.size
      assert_select ".allocations .planned-items h4", count: 2
      assert_select ".allocations li[data-course-id='#{@math.id}']" do
        assert_select "h4", "Textbook · Chapter 9"
        assert_select "h4", "Workbook · Chapter 9"
        assert_select ".list-facts", "0 of 2 done"
        assert_select ".planned-items > li > form .item-label", count: 3
        %w[10.1 Appendix Glossary].each do |label|
          assert_select ".planned-items > li > form .item-label", label
        end
      end
      assert_select ".allocations li[data-course-id='#{@physics.id}'] .planned-items > li > form .item-label", "Lab 1"
      assert_select ".allocations .item-label", text: "9.4", count: 0

      group_id = "planned_group_item_#{first_section.id}"
      assert_select ".planned-items > li", text: /Textbook · Chapter 9.*1 of 2 done/m
      assert_select "ul[aria-labelledby='#{group_id}']" do |groups|
        assert_equal %w[9.3 9.5], groups.first.css(".item-label").map(&:text)
        assert_select "input[type=checkbox][checked]", count: 1
        assert_select "form[action=?]", item_completion_path(last_section)
      end

      selection = plan.selection
      patch item_completion_path(last_section), params: { done: "1" }, headers: { "Referer" => root_url }
      follow_redirect!
      assert_select ".planned-items > li", text: /Textbook · Chapter 9.*2 of 2 done/m
      assert_equal today, last_section.reload.done_on
      patch item_completion_path(first_section), params: { done: "0" }, headers: { "Referer" => root_url }
      follow_redirect!
      assert_select ".planned-items > li", text: /Textbook · Chapter 9.*1 of 2 done/m
      assert_nil first_section.reload.done_on
      assert_equal selection, plan.selection
    end
  end

  test "an empty day looks intentional" do
    travel_to(@now) do
      get root_path
      assert_select "[data-status-rule=no_plan]"
      assert_select "svg[role=img] circle[stroke-dasharray='8 8']"
      assert_select "p", "No time allocated for today."
      assert_select "section[aria-labelledby=study-rhythm]", /No sessions yet this week/
      assert_select "section[aria-labelledby=self-evaluations]", /No check-ins yet/
      assert_select ".commitments", /Nothing due/
      assert_select 'select[name="course_id"]'
    end
  end
end
