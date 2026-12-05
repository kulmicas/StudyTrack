# The facts behind the Review page: twelve weeks of daily study and planned time ending today, and
# what follows from them (the 7-day trend, streaks of meeting the plan, course balance, self-grades,
# milestones and commitment outcomes). Display only: nothing here feeds the planner (see DECISIONS,
# "Check-in and planning").
#
# Time comes from DayActivity, clipped to study days and summed in seconds before rounding. Planned
# time is the first agreed plan for each day (its baseline), or the current allocations when a day
# was never agreed. Today is still running, so the comparisons (weeks, shares, balance) use full days
# up to yesterday; today only counts towards a streak once its plan is met.
class ReviewOverview
  WEEKS = 12
  LOADED_DAYS = WEEKS * 7 + 1 # 12 full weeks before today, plus today
  MIN_CHART_DAYS = 29         # 4 weeks plus today, so a short history still has room to grow
  BALANCE_DAYS = 28
  BEHIND_SHARE = 60           # a course below this % of its planned time is called out
  MILESTONE_HOURS = [ 10, 25, 50, 100, 200, 400 ].freeze

  Day = Data.define(:date, :seconds_by_course, :planned_by_course, :rest, :today) do
    def seconds = seconds_by_course.values.sum
    def minutes = (seconds / 60).floor
    def planned = planned_by_course.values.sum
    def planned? = planned.positive?
    def studied? = seconds >= 60
    # Every planned course reached its own target.
    def met? = planned? && met_minutes >= planned

    # Planned minutes actually covered: each course counts up to its own target, so extra time on one
    # course doesn't hide a gap on another.
    def met_minutes
      planned_by_course.sum { |id, target| [ (seconds_by_course.fetch(id, 0) / 60).floor, target ].min }
    end
  end

  # A run of seven full days, newest first in #weeks (index 0 ends yesterday).
  Week = Data.define(:from, :to, :seconds, :planned, :met_minutes, :covered) do
    def minutes = (seconds / 60).floor
    def share = (100 * met_minutes / planned if planned.positive?)
  end

  Streak = Data.define(:days, :from, :to)
  Balance = Data.define(:course, :seconds, :planned, :seconds_share, :planned_share) do
    def minutes = (seconds / 60).floor
    def met_percent = (100 * minutes / planned if planned.positive?)
    def behind? = planned >= 60 && met_percent < BEHIND_SHARE
  end
  Milestone = Data.define(:icon, :title, :detail)

  attr_reader :today

  def initialize(owner, now: Time.current)
    @study_day = StudyDay.new(owner)
    @now = now
    @today = @study_day.date_at(now)
    @first = today - (LOADED_DAYS - 1)
  end

  def days
    @days ||= (@first..today).map do |date|
      Day.new(date:, seconds_by_course: activities.fetch(date).seconds_by_course,
        planned_by_course: planned_by_date.fetch(date, {}), rest: plans[date]&.rest? || false, today: date == today)
    end
  end

  def full_days = days[0...-1]
  def today_day = days.last

  # The first day with study or a plan, or nil when there's nothing to review yet.
  def history_start
    return @history_start if defined?(@history_start)

    @history_start = days.find { |day| day.seconds.positive? || day.planned? }&.date
  end

  def any? = !history_start.nil?

  # Full days since the history started (0 on the first day).
  def history_days
    (today - history_start).to_i if any?
  end

  # The trend shows the whole window, or at least four weeks when the history is short. The count is
  # always 7n + 1, so the weekly axis labels land on today.
  def chart_days
    return [] unless any?

    count = (today - history_start).to_i + 1
    count = MIN_CHART_DAYS if count < MIN_CHART_DAYS
    count = ((count - 1) / 7.0).ceil * 7 + 1
    days.last([ count, LOADED_DAYS ].min)
  end

  # Trailing 7-day averages per day in hours (studied and planned). Nil before the history starts and
  # for today, which hasn't finished.
  def rolling_averages
    @rolling_averages ||= days.each_with_index.to_h do |day, index|
      if day.today || history_start.nil? || day.date < history_start
        [ day.date, nil ]
      else
        window = days[[ index - 6, 0 ].max..index].select { |row| row.date >= history_start }
        [ day.date, { studied: window.sum(&:seconds) / 3600.0 / window.size,
                      planned: window.sum(&:planned) / 60.0 / window.size } ]
      end
    end
  end

  def weeks
    @weeks ||= full_days.reverse.each_slice(7).map do |slice|
      from = slice.last.date
      Week.new(from:, to: slice.first.date, seconds: slice.sum(&:seconds), planned: slice.sum(&:planned),
        met_minutes: slice.sum(&:met_minutes), covered: any? && from >= history_start)
    end
  end

  def this_week = weeks.first

  # The four weeks before the last seven days, as far as the history goes.
  def prior_weeks = weeks[1..4].select(&:covered)

  def four_week_average
    rows = prior_weeks
    (rows.sum(&:seconds) / rows.size / 60).floor if rows.any?
  end

  # Positive when the last seven days beat the four weeks before them, in whole percent.
  def trend_percent
    average = four_week_average
    return if average.nil? || average.zero? || history_days < 7

    (100.0 * (this_week.minutes - average) / average).round
  end

  def total_seconds = days.sum(&:seconds)

  # Planned time met over the last 28 full days, for comparison with this week's share.
  def four_week_share
    window = full_days.last(BALANCE_DAYS)
    planned = window.sum(&:planned)
    (100 * window.sum(&:met_minutes) / planned if planned.positive?)
  end

  # Consecutive days meeting the plan, counting back from today. Rest days and unplanned days with
  # study are skipped; a planned day that fell short, or a day with no plan and no study, ends it.
  # Today joins once its plan is met and never breaks the streak while it's still running.
  def current_streak
    @current_streak ||= begin
      count = 0
      from = to = nil
      days.reverse_each do |day|
        next if day.today && !day.met?
        break if day.date < history_start.to_date

        case streak_step(day)
        when :count
          count += 1
          to ||= day.date
          from = day.date
        when :break then break
        end
      end
      Streak.new(days: count, from:, to:)
    end if any?
  end

  def best_streak
    @best_streak ||= begin
      best = Streak.new(days: 0, from: nil, to: nil)
      run = 0
      from = nil
      days.each do |day|
        next if day.today && !day.met?

        case streak_step(day)
        when :count
          run += 1
          from = day.date if run == 1
          best = Streak.new(days: run, from:, to: day.date) if run > best.days
        when :break then run = 0
        end
      end
      best
    end
  end

  def best_week = weeks.select(&:covered).max_by(&:seconds)

  # Rolling 28-day totals ending on each full day since the history allowed one; true when the latest
  # beats every earlier one and there are at least eight weeks to compare.
  def best_four_weeks?
    return false unless any? && history_days >= 56

    sums = full_days.each_index.filter_map do |index|
      next if index < 27 || full_days[index - 27].date < history_start

      full_days[index - 27..index].sum(&:seconds)
    end
    sums.last.positive? && sums[0...-1].all? { |sum| sums.last > sum }
  end

  # Each course's share of studied and of planned time over the last 28 full days, largest plan first.
  def balance
    @balance ||= begin
      window = full_days.last(BALANCE_DAYS)
      seconds = Hash.new(0)
      planned = Hash.new(0)
      window.each do |day|
        day.seconds_by_course.each { |id, value| seconds[id] += value }
        day.planned_by_course.each { |id, value| planned[id] += value }
      end
      total_seconds = seconds.values.sum
      total_planned = planned.values.sum
      (seconds.keys | planned.keys).filter_map do |id|
        next unless seconds[id].positive? || planned[id].positive?

        Balance.new(course: courses.fetch(id), seconds: seconds[id], planned: planned[id],
          seconds_share: total_seconds.positive? ? 100.0 * seconds[id] / total_seconds : 0.0,
          planned_share: total_planned.positive? ? 100.0 * planned[id] / total_planned : 0.0)
      end.sort_by { |row| [ -row.planned, -row.seconds, row.course.name ] }
    end
  end

  def behind_course = balance.select(&:behind?).min_by { |row| [ row.met_percent, -row.planned ] }

  # Earned only, most meaningful first; at most four.
  def milestones
    list = []
    hours = total_seconds / 3600
    if (mark = MILESTONE_HOURS.select { |step| hours >= step }.max)
      list << Milestone.new(icon: "trophy", title: "#{mark} hours logged", detail: "in #{span_label}")
    end
    if best_streak.days >= 5
      list << Milestone.new(icon: "flame", title: "#{best_streak.days}-day streak",
        detail: "best run on plan, #{range_label(best_streak.from, best_streak.to)}")
    end
    week = best_week
    if week && weeks.count(&:covered) >= 2 && week.seconds.positive?
      list << Milestone.new(icon: "award", title: "Best week: #{hours_label(week.seconds)}",
        detail: range_label(week.from, week.to))
    end
    on_plan = days.count(&:met?)
    list << Milestone.new(icon: "circle-check", title: "#{on_plan} days on plan", detail: "in #{span_label}") if on_plan >= 10
    list.first(4)
  end

  def self_grades
    check_ins.filter_map { |check_in| [ check_in.study_date, check_in.my_rating ] if check_in.my_rating }
  end

  def grade_average(days: BALANCE_DAYS)
    grades = self_grades.select { |date, _| date > today - days }.map(&:last)
    (grades.sum.to_f / grades.size).round(1) if grades.any?
  end

  def latest_notes(limit = 2)
    check_ins.select { |check_in| check_in.my_words.present? }.last(limit).reverse
  end

  # Commitments due in the window or resolved in it, by cutoff.
  def commitments
    @commitments ||= Commitment.where(due_on: @first..today)
      .or(Commitment.where(resolved_at: @study_day.boundary(@first)..@now))
      .by_cutoff(@study_day)
  end

  def commitment_outcomes
    commitments.group_by { |commitment| commitment.overdue?(@study_day, now: @now) ? "overdue" : commitment.outcome || "open" }
      .transform_values(&:size)
  end

  def commitment_status(commitment) = commitment.status_label(@study_day)

  def palette
    @palette ||= CoursePalette.new(courses.values.reject(&:archived_at))
  end

  def course_name(id) = courses.fetch(id).name

  def status_line
    @status_line ||= ReviewStatusLine.new(status_context)
  end

  def status_context
    behind = behind_course
    ReviewStatusLine::Context.build(
      date: today, history_days:,
      week_minutes: this_week.minutes, prior_minutes: prior_weeks.map(&:minutes),
      four_week_average:, total_minutes: (total_seconds / 60).floor,
      streak: current_streak&.days || 0, best_streak: best_streak.days,
      best_four_weeks: best_four_weeks?, since: since_label,
      behind_course: (behind && { name: behind.course.name, percent: behind.met_percent }),
      week_share: this_week.share
    )
  end

  # "the whole 12 weeks" or "8 weeks", for milestone captions.
  def span_label
    weeks = [ ((today - history_start).to_i / 7.0).ceil, 1 ].max
    weeks >= WEEKS ? "12 weeks" : "#{weeks} #{weeks == 1 ? 'week' : 'weeks'}"
  end

  private
    def streak_step(day)
      return :count if day.met?
      return :skip if day.rest || (!day.planned? && day.studied?)

      :break
    end

    def since_label
      return unless any?

      date = history_start
      part = date.day <= 10 ? "early" : (date.day <= 20 ? "mid-" : "late")
      part == "mid-" ? "mid-#{date.strftime('%B')}" : "#{part} #{date.strftime('%B')}"
    end

    def range_label(from, to)
      return from.strftime("%-d %b") if from == to

      from.month == to.month ? "#{from.day}–#{to.strftime('%-d %b')}" : "#{from.strftime('%-d %b')} – #{to.strftime('%-d %b')}"
    end

    def hours_label(seconds)
      minutes = (seconds / 60).floor
      hours, rest = minutes.divmod(60)
      return "#{rest} min" if hours.zero?

      rest.zero? ? "#{hours} h" : "#{hours} h #{rest} min"
    end

    def planned_by_date
      @planned_by_date ||= begin
        totals = Allocation.where(study_date: @first..today).group(:study_date, :course_id).sum(:minutes)
        by_date = totals.each_with_object({}) { |((date, id), minutes), rows| (rows[date] ||= {})[id] = minutes if minutes.positive? }
        plans.each_value do |plan|
          next unless plan.baseline

          by_date[plan.study_date] = plan.baseline.fetch("allocations").each_with_object({}) do |row, rows|
            rows[row.fetch("course_id")] = row.fetch("minutes") if row.fetch("minutes").positive?
          end
        end
        by_date
      end
    end

    def plans
      @plans ||= DayPlan.where(study_date: @first..today).index_by(&:study_date)
    end

    def check_ins
      @check_ins ||= CheckIn.where(study_date: @first..today).order(:study_date)
        .select(:study_date, :my_rating, :my_words).to_a
    end

    def activities
      @activities ||= begin
        sessions = StudySession.intersecting(@study_day.boundary(@first), @now).order(:started_at).to_a
        (@first..today).index_with do |date|
          DayActivity.new(study_day: @study_day, date:, now: @now, sessions:)
        end
      end
    end

    def courses
      @courses ||= begin
        ids = activities.values.flat_map { |activity| activity.seconds_by_course.keys }
        ids.concat(planned_by_date.values.flat_map(&:keys), commitments.map(&:course_id))
        Course.active.or(Course.where(id: ids.uniq)).index_by(&:id)
      end
    end
end
