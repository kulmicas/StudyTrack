# What the evening check-in page shows for one study day: the form (with the day's facts) until the
# owner checks in, then the conversation that the check-in started.
class CheckInPage
  attr_reader :owner, :date, :study_day, :status
  attr_writer :answers
  attr_accessor :revising

  delegate :check_in, :late?, :state, :thread, to: :status

  def initialize(owner:, date:, now: Time.current)
    @owner = owner
    @date = date
    @now = now
    @study_day = StudyDay.new(owner)
    @status = CheckInStatus.new(study_day:, date:)
  end

  def phase = check_in.nil? || revising ? :form : :chat

  # Values for the form: the rejected submission, else the saved answers.
  def answers = @answers || check_in

  def facts = @facts ||= CheckInFacts.new(study_day:, date:, now: @now)
  def palette = @palette ||= CoursePalette.new
  def assistant? = owner.assistant_ready?

  def rollover_label
    study_day.timezone.to_local(study_day.boundary(study_day.date_at(@now) + 1)).strftime("%H:%M")
  end

  # Before the rollover, yesterday can still be closed if it has no check-in.
  def yesterday_open?
    !late? && check_in.nil? && !CheckIn.exists?(study_date: date - 1)
  end

  # "What matters most": active courses, and upcoming deadlines in the next two weeks.
  def focus_options
    courses = Course.active.order(:name).map { |course| [ course.name, "course:#{course.id}" ] }
    deadlines = CheckIn.focus_deadlines(study_day, date:, now: @now).first(12)
      .map { |commitment| [ "#{commitment.title} · #{commitment.course.name} · #{commitment.due_on.strftime("%a %-d %b")}", "commitment:#{commitment.id}" ] }
    [ [ "Courses", courses ], [ "Deadlines", deadlines ] ].reject { |_, options| options.empty? }
  end

  def day_name = late? ? date.strftime("%A") : "today"
end
