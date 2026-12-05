require "test_helper"

class StudyDayTest < ActiveSupport::TestCase
  test "the date rolls over at the configured local hour" do
    day = StudyDay.new(User.new(timezone: "Europe/Helsinki", rollover_hour: 5))
    date = Date.new(2026, 2, 10)

    assert_equal Time.utc(2026, 2, 10, 3), day.boundary(date)
    assert_equal date - 1, day.date_at(Time.utc(2026, 2, 10, 2, 59, 59))
    assert_equal date, day.date_at(Time.utc(2026, 2, 10, 3))
    assert_equal date, day.date_at(Time.utc(2026, 2, 11, 2, 59, 59))
  end

  test "a nonexistent rollover hour uses the first valid instant" do
    day = StudyDay.new(User.new(timezone: "America/New_York", rollover_hour: 2))
    date = Date.new(2026, 3, 8)

    assert_equal Time.utc(2026, 3, 8, 7), day.boundary(date)
    assert_equal date - 1, day.date_at(day.boundary(date) - 1.second)
    assert_equal date, day.date_at(day.boundary(date))
    assert_equal 23.hours, day.interval(date).end - day.interval(date).begin
  end

  test "a repeated rollover hour uses its first occurrence" do
    day = StudyDay.new(User.new(timezone: "America/New_York", rollover_hour: 1))
    date = Date.new(2026, 11, 1)

    assert_equal Time.utc(2026, 11, 1, 5), day.boundary(date)
    assert_equal date - 1, day.date_at(Time.utc(2026, 11, 1, 4, 59, 59))
    assert_equal date, day.date_at(Time.utc(2026, 11, 1, 5))
    assert_equal date, day.date_at(Time.utc(2026, 11, 1, 6))
    assert_equal 25.hours, day.interval(date).end - day.interval(date).begin
  end

  test "owner-entered local times resolve in the owner's timezone" do
    day = StudyDay.new(User.new(timezone: "Europe/Helsinki", rollover_hour: 5))

    assert_equal Time.utc(2026, 11, 29, 12, 5), day.parse_instant("2026-11-29T14:05")
    assert_equal Time.utc(2026, 11, 29, 12, 5, 30), day.parse_instant("2026-11-29T14:05:30")
    assert_equal Time.utc(2026, 11, 29, 12), day.parse_instant("2026-11-29T12:00:00Z")
    assert_equal "2026-11-29T14:05", day.local_input_value(Time.utc(2026, 11, 29, 12, 5, 59))
    [ nil, "", "yesterday", "2026-02-31T10:00", "2026-11-29T24:00", "2026-11-29" ].each do |value|
      assert_nil day.parse_instant(value), value.inspect
    end
  end

  test "an unchanged minute keeps the stored seconds" do
    day = StudyDay.new(User.new(timezone: "Europe/Helsinki", rollover_hour: 5))
    stored = Time.utc(2026, 11, 29, 12, 5, 42.5r)

    assert_equal stored, day.parse_instant("2026-11-29T14:05", near: stored)
    assert_equal Time.utc(2026, 11, 29, 12, 6), day.parse_instant("2026-11-29T14:06", near: stored)
  end

  test "a repeated local hour picks the occurrence nearest the stored time and a skipped one is invalid" do
    day = StudyDay.new(User.new(timezone: "America/New_York", rollover_hour: 5))
    first = Time.utc(2026, 11, 1, 5, 30)   # 01:30 EDT
    second = Time.utc(2026, 11, 1, 6, 30)  # 01:30 EST

    assert_equal first, day.parse_instant("2026-11-01T01:30")
    assert_equal second, day.parse_instant("2026-11-01T01:30", near: second + 5.minutes)
    assert_nil day.parse_instant("2026-03-08T02:30")
  end
end
