class StudyDay
  attr_reader :timezone

  def initialize(owner)
    @timezone = TZInfo::Timezone.get(owner.timezone)
    @rollover_hour = owner.rollover_hour
  end

  def date_at(instant = Time.current)
    local_date = timezone.to_local(instant).to_date
    instant < boundary(local_date) ? local_date - 1 : local_date
  end

  def interval(date)
    boundary(date)...boundary(date + 1)
  end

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

  def boundary(date)
    wall_time = Time.utc(date.year, date.month, date.day, @rollover_hour)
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
