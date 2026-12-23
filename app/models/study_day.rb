# The owner's study days: half-open intervals from one rollover to the next. A changed timezone or
# rollover hour applies from the next study day on. Earlier days keep the hours they had
# (User#past_study_days), so changing the setting never moves recorded study to another date.
class StudyDay
  # One timezone and rollover hour. ends_on and ends_at are the first study date and instant it no
  # longer applies to; nil for the current one.
  Hours = Data.define(:timezone, :rollover_hour, :ends_on, :ends_at) do
    def date_at(instant)
      local_date = timezone.to_local(instant).to_date
      instant < boundary(local_date) ? local_date - 1 : local_date
    end

    def boundary(date)
      wall_time = Time.utc(date.year, date.month, date.day, rollover_hour)
      periods = timezone.periods_for_local(wall_time)
      # On a repeated hour use its first occurrence to keep the boundary monotonic.
      return periods.map { |period| wall_time - period.observed_utc_offset }.min if periods.any?

      # A skipped rollover falls at the clock transition, the first valid instant.
      timezone.transitions_up_to(wall_time + 2.days, wall_time - 2.days).find do |transition|
        instant = transition.at.to_time
        gap_start = instant + transition.previous_offset.observed_utc_offset
        gap_end = instant + transition.offset.observed_utc_offset
        (gap_start...gap_end).cover?(wall_time)
      end.at.to_time
    end
  end

  # The owner's past_study_days once new hours replace the current ones at `now`.
  def self.history_after_change(owner, timezone:, rollover_hour:, now: Time.current)
    kept = owner.past_study_days.select { |row| Time.iso8601(row.fetch("ends_at")) <= now }
    in_force = new(owner).hours_at(now)
    replacement = Hours.new(TZInfo::Timezone.get(timezone), rollover_hour, nil, nil)
    return kept if [ in_force.timezone, in_force.rollover_hour ] == [ replacement.timezone, replacement.rollover_hour ]

    today = new(owner).date_at(now)
    ends_on, ends_at = if replacement.date_at(now) > today
      [ replacement.date_at(now), now ] # The new hours are already in a later day, so it starts now.
    else
      [ today + 1, replacement.boundary(today + 1) ]
    end
    kept + [ { "timezone" => in_force.timezone.name, "rollover_hour" => in_force.rollover_hour,
      "ends_on" => ends_on.iso8601, "ends_at" => ends_at.utc.iso8601(6) } ]
  end

  attr_reader :timezone

  def initialize(owner)
    @timezone = TZInfo::Timezone.get(owner.timezone)
    @past = owner.past_study_days.map do |row|
      Hours.new(TZInfo::Timezone.get(row.fetch("timezone")), row.fetch("rollover_hour"),
        Date.iso8601(row.fetch("ends_on")), Time.iso8601(row.fetch("ends_at")))
    end
    @current = Hours.new(@timezone, owner.rollover_hour, nil, nil)
  end

  def hours_at(instant) = @past.find { |hours| instant < hours.ends_at } || @current

  def date_at(instant = Time.current)
    hours = hours_at(instant)
    previous = previous_to(hours)
    date = hours.date_at(instant)
    date = [ date, hours.ends_on - 1 ].min if hours.ends_on
    previous ? [ date, previous.ends_on ].max : date
  end

  def boundary(date)
    hours = @past.find { |past| date < past.ends_on } || @current
    previous = previous_to(hours)
    instant = hours.boundary(date)
    instant = [ instant, hours.ends_at ].min if hours.ends_at
    return instant unless previous

    date == previous.ends_on ? previous.ends_at : [ instant, previous.ends_at ].max
  end

  def interval(date)
    boundary(date)...boundary(date + 1)
  end

  # When the evening of a study day starts: the day is far enough along to close it.
  EVENING_HOUR = 18

  def evening_at(date)
    Hours.new(timezone, EVENING_HOUR, nil, nil).boundary(date).clamp(boundary(date), boundary(date + 1))
  end

  def evening?(instant = Time.current) = instant >= evening_at(date_at(instant))

  # Owner-entered time to an instant. Accepts ISO 8601 with an offset, or local wall-clock time
  # ("2026-11-29T14:05", from <input type="datetime-local">) in the owner's timezone. A repeated
  # local hour resolves to the occurrence nearest `near`; a skipped one (DST gap) returns nil.
  # If the minute matches `near`, `near` is returned so seconds the form could not show survive.
  def parse_instant(value, near: nil)
    return unless value.is_a?(String)

    value = value.strip
    return Time.iso8601(value) if value.match?(/(?:Z|[+-]\d\d:\d\d)\z/)

    match = value.match(/\A(\d{4})-(\d\d)-(\d\d)[T ](\d\d):(\d\d)(?::(\d\d))?\z/) or return
    year, month, day, hour, minute, second = match.captures.map(&:to_i)
    return unless Date.valid_date?(year, month, day) && hour < 24 && minute < 60 && second < 60

    wall = Time.utc(year, month, day, hour, minute, second)
    candidates = timezone.periods_for_local(wall).map { |period| wall - period.observed_utc_offset }
    instant = near ? candidates.min_by { |candidate| (candidate - near).abs } : candidates.min
    return near if instant && near && match[6].nil? && near.utc.change(sec: 0) == instant

    instant
  rescue ArgumentError
    nil
  end

  # The value for <input type="datetime-local">, minute precision, in the owner's timezone.
  def local_input_value(instant)
    timezone.to_local(instant).strftime("%Y-%m-%dT%H:%M") if instant
  end

  private
    def previous_to(hours)
      index = @past.index(hours) || @past.size
      @past[index - 1] if index.positive?
    end
end
