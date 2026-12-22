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

  test "a new timezone starts with the next study day and leaves past days alone" do
    owner = User.new(timezone: "Asia/Tokyo", rollover_hour: 5)
    now = Time.utc(2026, 2, 9, 23) # Tuesday 08:00 in Tokyo, Monday 15:00 in Los Angeles
    before = StudyDay.new(owner)
    past = (Date.new(2026, 2, 1)..Date.new(2026, 2, 10)).to_h { |date| [ date, before.boundary(date) ] }

    move(owner, "America/Los_Angeles", 5, now)
    day = StudyDay.new(owner)
    past.each { |date, boundary| assert_equal boundary, day.boundary(date) }
    assert_equal Date.new(2026, 2, 10), day.date_at(now), "today stays today"
    assert_equal Time.utc(2026, 2, 11, 13), day.boundary(Date.new(2026, 2, 11)), "then 05:00 in Los Angeles"
    assert_contiguous day, Time.utc(2026, 2, 7), Time.utc(2026, 2, 14)

    # Changing back the same day leaves nothing behind.
    move(owner, "Asia/Tokyo", 5, now + 1.hour)
    assert_empty owner.past_study_days
  end

  test "moving to a timezone already in a later day starts that day now" do
    owner = User.new(timezone: "America/Los_Angeles", rollover_hour: 5)
    now = Time.utc(2026, 2, 10, 6) # Monday 22:00 in Los Angeles, Tuesday 15:00 in Tokyo
    move(owner, "Asia/Tokyo", 5, now)
    day = StudyDay.new(owner)

    assert_equal now, day.boundary(Date.new(2026, 2, 10))
    assert_equal Date.new(2026, 2, 9), day.date_at(now - 1.second), "the evening before the move stays on Monday"
    assert_equal Date.new(2026, 2, 10), day.date_at(now)
    assert_contiguous day, Time.utc(2026, 2, 7), Time.utc(2026, 2, 14)

    # A second move on a later day keeps both earlier stretches.
    move(owner, "Europe/Helsinki", 4, Time.utc(2026, 2, 12, 12))
    assert_equal 2, owner.past_study_days.size
    assert_equal now, StudyDay.new(owner).boundary(Date.new(2026, 2, 10))
    assert_contiguous StudyDay.new(owner), Time.utc(2026, 2, 7), Time.utc(2026, 2, 18)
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

  private
    def move(owner, timezone, rollover_hour, now)
      owner.past_study_days = StudyDay.history_after_change(owner, timezone:, rollover_hour:, now:)
      owner.assign_attributes(timezone:, rollover_hour:)
    end

    # Every instant falls inside the interval of its own study date, and dates never go back.
    def assert_contiguous(day, from, to)
      dates = (from.to_i..to.to_i).step(30.minutes.to_i).map do |seconds|
        instant = Time.at(seconds).utc
        date = day.date_at(instant)
        assert_includes day.interval(date), instant, "#{instant} on #{date}"
        date
      end
      assert_equal dates.sort, dates
    end
end
