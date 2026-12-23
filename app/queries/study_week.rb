# One calendar week of study days, Monday to Sunday: the time recorded per course and what is left of
# the owner's weekly targets. `date` is the study day the week is seen from.
class StudyWeek
  DAYS = 7

  attr_reader :date, :first

  # The last `count` weeks, oldest first, ending with the week of `date`.
  def self.recent(count, study_day:, date:, now: Time.current, course: nil)
    starts = (0...count).map { |index| date.beginning_of_week - (index * DAYS) }.reverse
    sessions = StudySession.intersecting(study_day.boundary(starts.first), now)
    sessions = sessions.where(course:) if course
    sessions = sessions.includes(:course).order(:started_at).to_a
    starts.map { |start| new(study_day:, date: [ start + DAYS - 1, date ].min, now:, sessions:) }
  end

  def initialize(study_day:, date:, now: Time.current, sessions: nil)
    @date = date
    @first = date.beginning_of_week
    sessions ||= StudySession.intersecting(study_day.boundary(first), study_day.boundary(first + DAYS))
      .includes(:course).order(:started_at).to_a
    @days = (first...first + DAYS).map { |day| DayActivity.new(study_day:, date: day, now:, sessions:) }
  end

  def minutes_for(course) = (@days.sum { |day| day.seconds_for_course(course) } / 60).floor
  def total_minutes = (@days.sum(&:total_seconds) / 60).floor

  # nil without a weekly target.
  def left_for(course)
    [ course.weekly_minutes - minutes_for(course), 0 ].max if course.weekly_minutes
  end

  # Study days left to use, `date` included.
  def days_left = (first + DAYS - date).to_i
end
