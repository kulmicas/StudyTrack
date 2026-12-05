require "test_helper"

class StudyOperationsTest < ActiveSupport::TestCase
  setup do
    User.create!(id: 1, timezone: "Etc/UTC")
    @course = Ops::UpsertCourse.call(actor: "owner", name: "Math", color: "#637e71")
    @other_course = Ops::UpsertCourse.call(actor: "owner", name: "Physics", color: "#6a729f")
    @date = Date.new(2026, 11, 28)
  end

  test "start and stop take their times from the server and audit the change" do
    start = Time.utc(2026, 11, 28, 12)
    timer = travel_to(start) { Ops::StartTimer.call(actor: "owner", course_id: @course.id) }

    assert_equal start, timer.started_at
    assert timer.running?
    assert_equal "start_timer", Event.last.op
    assert_nil Event.last.before

    assert_no_difference "Event.count" do
      assert_raises(Ops::Command::Rejected) do
        Ops::StartTimer.call(actor: "owner", course_id: @other_course.id)
      end
    end

    finish = start + 42.minutes + Rational(123456, 1_000_000)
    travel_to(finish, with_usec: true) do
      Ops::StopTimer.call(actor: "owner", session_id: timer.id)
      replacement = Ops::StartTimer.call(actor: "owner", course_id: @other_course.id)
      assert_raises(Ops::Command::Rejected) { Ops::StopTimer.call(actor: "owner", session_id: timer.id) }
      assert replacement.reload.running?
    end

    assert_equal finish, timer.reload.ended_at
    event = Event.find_by!(op: "stop_timer")
    assert_equal "owner", event.actor
    assert_equal timer.id, event.entity_id
    assert_nil event.before["ended_at"]
    assert_equal finish, Time.iso8601(event.after.fetch("ended_at"))
  end

  test "editing and deleting require a stopped session and audit the old values" do
    start = Time.utc(2026, 11, 28, 12)
    finish = start + 30.minutes
    session = travel_to(start) { Ops::StartTimer.call(actor: "owner", course_id: @course.id) }

    assert_raises(Ops::Command::Rejected) { Ops::DeleteSession.call(actor: "owner", session_id: session.id) }

    travel_to(finish) { Ops::StopTimer.call(actor: "owner", session_id: session.id) }
    change = { actor: "owner", session_id: session.id, course_id: @other_course.id,
               started_at: start + 1.minute, ended_at: finish, note: "Corrected" }
    assert_raises(Ops::Command::Rejected) do
      Ops::EditSession.call(**change.merge(ended_at: Time.current + 1.hour))
    end
    Ops::EditSession.call(**change)

    assert_equal "timer", session.reload.source
    assert_equal @course.id, Event.last.before["course_id"]
    assert_equal @other_course.id, Event.last.after["course_id"]
    assert_equal "Corrected", Event.last.after["note"]

    Ops::DeleteSession.call(actor: "owner", session_id: session.id)
    assert_not StudySession.exists?(session.id)
    assert_nil Event.last.after
    assert_equal "Corrected", Event.last.before["note"]
  end

  test "a day plan upserts by date and course with zero distinct from removal" do
    entry = { course_id: @course.id, minutes: 0, nudge: "Read chapter 2" }
    Ops::ReplanDay.call(actor: "agent:test-model", study_date: @date, expected_revision: 0, operation_id: "zero", entries: [ entry ])

    row = Allocation.find_by!(study_date: @date, course: @course)
    assert_equal 0, row.minutes
    change = Event.find_by!(entity_type: "Allocation", entity_id: row.id)
    assert_equal "agent:test-model", change.actor
    assert_equal "Read chapter 2", change.after["nudge"]

    Ops::ReplanDay.call(actor: "owner", study_date: @date, expected_revision: 1, operation_id: "increase", entries: [ entry.merge(minutes: 1440) ])
    Ops::ReplanDay.call(actor: "owner", study_date: @date + 1, expected_revision: 0, operation_id: "next-date", entries: [ entry.merge(minutes: 30) ])
    assert_equal 1440, row.reload.minutes
    assert_equal 2, Allocation.count

    Ops::ReplanDay.call(actor: "owner", study_date: @date, expected_revision: 2, operation_id: "remove", entries: [ entry.merge(minutes: nil) ])
    assert_equal 1, Allocation.count
    removal = Event.where(entity_type: "Allocation", entity_id: row.id).last
    assert_nil removal.after
    assert_equal 1440, removal.before["minutes"]
  end

  test "invalid plans roll back all rows and events" do
    [ -1, 1441, "20.5" ].each do |invalid_minutes|
      assert_no_difference [ "Allocation.count", "Event.count" ] do
        assert_raises(ActiveRecord::RecordInvalid) do
          Ops::ReplanDay.call(actor: "owner", study_date: @date, expected_revision: 0, operation_id: "invalid", entries: [
            { course_id: @course.id, minutes: 25 }, { course_id: @other_course.id, minutes: invalid_minutes }
          ])
        end
      end
    end
    assert_raises(ArgumentError) { Ops::ReplanDay.call(actor: "", study_date: @date, expected_revision: 0, operation_id: "invalid", entries: []) }
  end
end
