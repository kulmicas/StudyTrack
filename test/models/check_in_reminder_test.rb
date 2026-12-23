require "test_helper"

class CheckInReminderTest < ActiveSupport::TestCase
  DATE = Date.new(2026, 11, 30)

  setup do
    @owner = User.create!(id: 1, timezone: "Europe/Helsinki", rollover_hour: 5)
    @course = Ops::UpsertCourse.call(actor: "owner", name: "Math", color: "#638278")
  end

  # Helsinki is UTC+2 in November.
  def reminder(hour, minute = 0, date: DATE) = CheckInReminder.new(@owner, now: Time.utc(date.year, date.month, date.day, hour, minute) - 2.hours)

  test "tonight's check-in is due from 18:00 until the rollover" do
    assert_not reminder(17, 59).due?
    assert_equal Time.utc(2026, 11, 30, 16), reminder(17, 59).evening_at
    assert reminder(18).due?
    assert_nil reminder(18).evening_at
    assert reminder(4, 59, date: DATE + 1).due?
    assert_equal DATE, reminder(4, 59, date: DATE + 1).date
    assert_not reminder(5, 0, date: DATE + 1).due?
  end

  test "it stops once answered, and nags nobody without courses" do
    travel_to(Time.utc(2026, 11, 30, 18)) do
      Ops::SaveCheckIn.call(actor: "owner", study_date: DATE, my_rating: 4, tomorrow_load: "light")
    end
    assert_not reminder(20).due?

    CheckIn.delete_all
    assert reminder(20).due?
    Ops::SetCourseArchived.call(actor: "owner", course_id: @course.id, archived: true)
    assert_not reminder(20).due?
  end

  test "a missed day is offered the next morning only when there was something to close" do
    assert_nil reminder(9, date: DATE + 1).missed_date

    StudySession.create!(course: @course, started_at: Time.utc(2026, 11, 30, 10), ended_at: Time.utc(2026, 11, 30, 11), source: "manual")
    assert_equal DATE, reminder(9, date: DATE + 1).missed_date
    assert_nil reminder(19, date: DATE + 1).missed_date, "tonight's check-in comes first"

    DayPlan.create!(study_date: DATE, rest: true)
    assert_nil reminder(9, date: DATE + 1).missed_date
  end
end
