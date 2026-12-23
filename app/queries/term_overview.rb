# The term at a glance: where each active course stands and the deadlines ahead, week by week. Facts
# only: time recorded this week against the owner's own target, work done, and the pace the work still
# needs. PlanResult stays the only verdict, and only on days.
class TermOverview
  Standing = Data.define(:course, :minutes, :target, :left, :work_done, :work_total, :next_deadline, :runway,
    :unanswered, :last_studied_on) do
    def progress = target ? [ minutes.fdiv(target), 1.0 ].min : 0.0
  end

  Week = Data.define(:starts_on, :commitments)

  # How many weeks the strip shows. Later deadlines are still listed.
  WEEKS = 8

  attr_reader :date, :study_day, :week

  def initialize(owner, courses: nil, now: Time.current)
    @study_day = StudyDay.new(owner)
    @now = now
    @date = @study_day.date_at(now)
    @week = StudyWeek.new(study_day: @study_day, date:, now:)
    @courses = courses
  end

  def courses = @courses ||= Course.active.order(:id).to_a
  def standings = @standings ||= courses.map { |course| standing(course) }

  # Together, for the courses that have a weekly target.
  def target = standings.filter_map(&:target).sum
  def target_minutes = standings.select(&:target).sum(&:minutes)

  def unanswered = open_commitments.first
  def upcoming = open_commitments.last

  # Every week with a deadline ahead, in order.
  def weeks
    @weeks ||= upcoming.group_by { |commitment| week_of(commitment) }.sort.map { |starts_on, rows| Week.new(starts_on:, commitments: rows) }
  end

  # The next WEEKS weeks, empty ones included, so the busy ones stand out.
  def strip
    (0...WEEKS).map do |index|
      starts_on = week.first + (index * 7)
      weeks.find { |row| row.starts_on == starts_on } || Week.new(starts_on:, commitments: [])
    end
  end

  def runway(commitment)
    Runway.for(commitment, items: work_by_commitment.fetch(commitment.id, []), days_left: days_left(commitment))
  end

  def days_left(commitment) = commitment.display_days_left(study_day, now: @now)

  private
    def standing(course)
      items = items_by_course.fetch(course.id, [])
      next_deadline = upcoming.find { |commitment| commitment.course_id == course.id }
      Standing.new(course:, minutes: week.minutes_for(course), target: course.weekly_minutes, left: week.left_for(course),
        work_done: items.count(&:done?), work_total: items.size, next_deadline:,
        runway: (runway(next_deadline) if next_deadline),
        unanswered: unanswered.count { |commitment| commitment.course_id == course.id },
        last_studied_on: last_studied[course.id]&.then { |instant| study_day.date_at(instant) })
    end

    def open_commitments
      @open_commitments ||= Commitment.where(course: courses).upcoming.includes(:course).by_cutoff(study_day)
        .partition { |commitment| commitment.overdue?(study_day, now: @now) }
    end

    # A deadline in a zone behind the owner's can still be open the day after its date.
    def week_of(commitment) = [ commitment.due_on.beginning_of_week, week.first ].max

    def items
      @items ||= Item.where(archived_at: nil).joins(:list).merge(List.active).where(lists: { course: courses })
        .includes(:commitment, :list).to_a
    end

    def items_by_course = @items_by_course ||= items.group_by { |item| item.list.course_id }
    def work_by_commitment = @work_by_commitment ||= items.select(&:commitment_id).group_by(&:commitment_id)
    def last_studied = @last_studied ||= StudySession.where(course: courses).group(:course_id).maximum(:started_at)
end
