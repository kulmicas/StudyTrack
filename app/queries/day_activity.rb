class DayActivity
  attr_reader :sessions, :seconds_by_course

  def initialize(study_day:, date:, now: Time.current, sessions: nil)
    interval = study_day.interval(date)
    @from = interval.begin
    @to = [ interval.end, now ].min
    @sessions = if @to <= @from
      []
    elsif sessions
      sessions.select { |session| session.started_at < @to && (session.ended_at.nil? || session.ended_at > @from) }
    else
      StudySession.intersecting(@from, @to).includes(:course).order(:started_at).to_a
    end
    @seconds_by_course = @sessions.group_by(&:course_id).transform_values do |sessions|
      sessions.sum { |session| seconds_for(session) }
    end
  end

  def seconds_for(session)
    [ session.ended_at || @to, @to ].min - [ session.started_at, @from ].max
  end

  def minutes_for(course)
    (seconds_for_course(course) / 60).floor
  end

  def total_minutes
    (total_seconds / 60).floor
  end

  def seconds_for_course(course)
    @seconds_by_course.fetch(course.id, 0)
  end

  def total_seconds
    @seconds_by_course.values.sum
  end
end
