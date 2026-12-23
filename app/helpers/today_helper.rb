module TodayHelper
  def planned_item_groups(items)
    items.group_by do |item|
      item.group_label.present? ? [ item.list_id, item.group_label ] : item.id
    end.values
  end

  def elapsed_label(seconds)
    hours, remainder = [ seconds.to_i, 0 ].max.divmod(3600)
    minutes, seconds = remainder.divmod(60)
    format("%02d:%02d:%02d", hours, minutes, seconds)
  end

  def session_range(study_session, timezone)
    from = timezone.to_local(study_session.started_at).strftime("%-H:%M")
    to = study_session.ended_at ? timezone.to_local(study_session.ended_at).strftime("%-H:%M") : "now"
    "#{from}–#{to}"
  end

  SMALL_WORDS = %w[a an and for in of on the to].freeze

  # "Linear Algebra" → "LA", "History of Architecture" → "HoA". At most three letters.
  def course_initials(course)
    course.name.split(/\s+/).first(3).map { |word| SMALL_WORDS.include?(word.downcase) ? word[0].downcase : word[0].upcase }.join
  end

  def greeting(local_time)
    case local_time.hour
    when 5...12 then "Good morning."
    when 12...18 then "Good afternoon."
    else "Good evening."
    end
  end

  # "2h 22m", "45m", "—" for the week chart.
  def short_minutes(minutes)
    return "—" unless minutes.positive?

    hours, rest = minutes.divmod(60)
    hours.zero? ? "#{rest}m" : "#{hours}h #{rest}m"
  end

  # "45m", "1h", "1h 15m" for the focus bars.
  def hm(minutes)
    hours, rest = [ minutes.to_i, 0 ].max.divmod(60)
    return "#{rest}m" if hours.zero?

    rest.zero? ? "#{hours}h" : "#{hours}h #{rest}m"
  end

  # "2h22", "45m": the week chart's day totals on phones.
  def compact_minutes(minutes)
    return "—" unless minutes.positive?

    hours, rest = minutes.divmod(60)
    hours.zero? ? "#{rest}m" : format("%dh%02d", hours, rest)
  end

  # The clock in the ring: "12:18" under an hour, "1:02:03" above.
  def clock_label(seconds)
    hours, remainder = [ seconds.to_i, 0 ].max.divmod(3600)
    minutes, seconds = remainder.divmod(60)
    hours.zero? ? format("%02d:%02d", minutes, seconds) : format("%d:%02d:%02d", hours, minutes, seconds)
  end

  def countdown_label(days)
    case days
    when ..-1 then "#{-days} #{"day".pluralize(-days)} ago"
    when 0 then "Today"
    when 1 then "Tomorrow"
    else "#{days} days"
    end
  end

  def outcome_question(commitment)
    case commitment.kind
    when "submission" then "Did you hand in #{commitment.title}?"
    when "exam" then "Did you take #{commitment.title}?"
    when "gate" then "Are you eligible for #{commitment.title}?"
    else "Did you finish #{commitment.title}?"
    end
  end
end
