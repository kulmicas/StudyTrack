require "test_helper"

class DayActivityTest < ActiveSupport::TestCase
  test "completed sessions split by elapsed time at a DST rollover" do
    day = StudyDay.new(User.new(timezone: "America/New_York", rollover_hour: 2))
    date = Date.new(2026, 3, 8)
    course = Course.create!(name: "History", color: "#a08665")
    session = StudySession.create!(course: course, source: :manual,
      started_at: day.boundary(date) - 50.minutes, ended_at: day.boundary(date) + 25.minutes)
    now = session.ended_at + 1.minute

    previous = DayActivity.new(study_day: day, date: date - 1, now: now)
    current = DayActivity.new(study_day: day, date: date, now: now)

    assert_equal [ session ], previous.sessions
    assert_equal [ session ], current.sessions
    assert_equal 50, previous.minutes_for(course)
    assert_equal 25, current.minutes_for(course)
    assert_equal 25, current.total_minutes
  end

  test "a running session counts up to now on each side of rollover" do
    day = StudyDay.new(User.new(timezone: "Etc/UTC", rollover_hour: 5))
    date = Date.new(2026, 11, 29)
    course = Course.create!(name: "Geometry", color: "#a08665")
    boundary = day.boundary(date)
    StudySession.create!(course: course, source: :timer, started_at: boundary - 3.minutes)

    assert_equal 3, DayActivity.new(study_day: day, date: date - 1, now: boundary + 4.minutes).total_minutes
    assert_equal 4, DayActivity.new(study_day: day, date: date, now: boundary + 4.minutes).total_minutes
    assert_empty DayActivity.new(study_day: day, date: date + 1, now: boundary + 4.minutes).sessions
  end
end
