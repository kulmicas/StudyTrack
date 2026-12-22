# Read model for the Today dashboard: the ring, the week's rhythm, the self-evaluation keys and the
# facts behind the status line. Built from DayActivity per study day, so sessions are clipped to the
# half-open study-day interval and seconds are summed before rounding to minutes.
class TodayDashboard
  Segment = Data.define(:course, :minutes)
  WeekDay = Data.define(:date, :minutes, :segments, :rest, :today) do
    def studied? = minutes.positive?
  end
  Evaluation = Data.define(:date, :rating, :state) # state: :rated, :rest, :open (today), :missing
  WEEK = 7

  attr_reader :date, :activity, :allocations, :palette, :result

  def initialize(study_day:, date:, now:, activity:, allocations:, plan:, running:, check_in_state:, evening:, has_courses: Course.active.exists?)
    @study_day, @date, @now = study_day, date, now
    @activity, @allocations, @plan, @running = activity, allocations, plan, running
    @check_in_state, @evening, @has_courses = check_in_state, evening, has_courses
    @result = PlanResult.for_date(study_day:, date:, activity:)
    @palette = CoursePalette.new
  end

  def planned_minutes = @planned_minutes ||= allocations.sum(&:minutes)

  # The ring (as in the v2 prototype): one arc per course with planned minutes today, its length the
  # course's share of the day's planned total. Each arc is a grey track filled in the course colour
  # by its target's progress, full once kept; studied includes the running session. Lengths are in SVG units
  # on a circle of RING_RADIUS; consecutive arcs leave a gap that clears their round caps.
  Arc = Data.define(:course, :planned, :studied, :offset, :length, :filled)
  RING_RADIUS = 96
  RING_STROKE = 15
  RING_GAP = RING_STROKE + 7

  def ring_circumference = 2 * Math::PI * RING_RADIUS

  def ring_arcs
    planned = allocations.select { |allocation| allocation.minutes.positive? }
    gap = planned.size > 1 ? RING_GAP : 0
    cursor = 0.0
    planned.map do |allocation|
      span = ring_circumference * allocation.minutes / planned_minutes
      studied = activity.minutes_for(allocation.course)
      length = [ span - gap, 1 ].max
      arc = Arc.new(course: allocation.course, planned: allocation.minutes, studied:, offset: cursor + gap / 2.0,
        length:, filled: length * result.target(allocation.course_id).progress)
      cursor += span
      arc
    end
  end

  # The course the timer offers first: the one that matters most until it is kept, then the first
  # course on the plan with something left.
  def next_course
    open = result.targets.reject(&:kept?)
    ids = [ open.find(&:matters_most), *open ].compact.map(&:course_id).uniq
    active = Course.active.where(id: ids).index_by(&:id)
    ids.filter_map { |id| active[id] }.first
  end

  # The last seven study days, oldest first, ending today.
  def week
    @week ||= begin
      rest_dates = DayPlan.where(study_date: week_dates, rest: true).pluck(:study_date).to_set
      week_dates.map do |day|
        day_activity = day == date ? activity : DayActivity.new(study_day: @study_day, date: day, now: @now)
        courses = day_activity.sessions.map(&:course).uniq(&:id).sort_by { |course| palette.slot(course) }
        courses.each { |course| week_seconds_by_course[course.id] += day_activity.seconds_for_course(course) }
        segments = courses.filter_map do |course|
          minutes = day_activity.minutes_for(course)
          Segment.new(course:, minutes:) if minutes.positive?
        end
        WeekDay.new(date: day, minutes: day_activity.total_minutes, segments:, rest: rest_dates.include?(day), today: day == date)
      end
    end
  end

  def week_minutes = week.sum(&:minutes)
  def week_study_days = week.count(&:studied?)
  def week_peak = week.map(&:minutes).max.to_i

  def week_minutes_for(course)
    week
    (week_seconds_by_course[course.id] / 60).floor
  end

  def evaluations
    @evaluations ||= begin
      ratings = CheckIn.where(study_date: week_dates).pluck(:study_date, :my_rating).to_h
      week.map do |day|
        rating = ratings[day.date]
        state = if rating then :rated
        elsif day.rest then :rest
        elsif day.today then :open
        else :missing
        end
        Evaluation.new(date: day.date, rating:, state:)
      end
    end
  end

  def evaluation_average
    ratings = evaluations.filter_map(&:rating)
    (ratings.sum.to_f / ratings.size).round(1) if ratings.any?
  end

  # The nearest open commitment due within a few days whose course has had little time this week and
  # isn't already looked after: today's work on it is kept, or it is what matters most today.
  def due_soon
    Commitment.where(course: Course.active).upcoming.includes(:course).by_cutoff(@study_day).each do |commitment|
      next if commitment.overdue?(@study_day, now: @now)

      days = commitment.display_days_left(@study_day, now: @now)
      break if days > TodayStatusLine::DUE_SOON_DAYS

      target = result.target(commitment.course_id)
      next if target && (target.kept? || target.matters_most)

      logged = week_minutes_for(commitment.course)
      if logged < TodayStatusLine::LITTLE_LOGGED
        return { title: commitment.title, course: commitment.course.name, days_left: days, logged_minutes: logged }
      end
    end
    nil
  end

  def status_line
    TodayStatusLine.new(TodayStatusLine::Context.build(
      date:, running_course: @running&.course&.name,
      running_minutes: @running ? ((@now - @running.started_at) / 60).floor : 0,
      planned_minutes:, studied_minutes: activity.total_minutes, courses_planned: result.targets.size,
      minutes_left: result.minutes_left, percent: result.percent, plan_complete: result.complete?, matters_most:,
      due_soon:, evening: @evening, check_in_open: @check_in_state.in?([ :open, :failed ]),
      rest_day: @plan.rest?, plan_exists: @plan.persisted?, sessions_today: activity.sessions.any?,
      has_courses: @has_courses
    ))
  end

  private
    def matters_most
      target = result.matters_most or return
      deadline = target.commitment if target.commitment&.outcome.nil?
      { course: Course.find(target.course_id).name, kept: target.kept?, minutes_left: target.minutes_left,
        items_left: target.items_left, deadline: deadline&.title,
        days_left: deadline&.display_days_left(@study_day, now: @now) }
    end

    def week_dates = ((date - (WEEK - 1))..date).to_a
    def week_seconds_by_course = @week_seconds_by_course ||= Hash.new(0)
end
