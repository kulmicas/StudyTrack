# Read model for the agent-led course setup and first-plan flow (/onboarding).
class OnboardingPage
  THREAD_LIMIT = 30
  CourseSummary = Data.define(:course, :commitments, :items)

  attr_reader :owner, :study_day, :date

  def initialize(owner:, now: Time.current)
    @owner = owner
    @study_day = StudyDay.new(owner)
    @date = @study_day.date_at(now)
  end

  def palette = @palette ||= CoursePalette.new(courses)
  def assistant? = owner.assistant_ready?

  def courses
    @courses ||= Course.active.order(:id).to_a
  end

  def course_summaries
    @course_summaries ||= begin
      ids = courses.map(&:id)
      commitments = Commitment.where(course_id: ids).upcoming.group(:course_id).count
      items = Item.open.joins(:list).merge(List.active).where(lists: { course_id: ids })
        .group("lists.course_id").count
      courses.map do |course|
        CourseSummary.new(course:, commitments: commitments.fetch(course.id, 0), items: items.fetch(course.id, 0))
      end
    end
  end

  def today_plan
    @today_plan ||= DayPlan.for_date(date)
  end

  def allocations
    @allocations ||= Allocation.where(study_date: date).where("minutes > 0").includes(:course).order(:course_id).to_a
  end

  def today_minutes = allocations.sum(&:minutes)
  def today_planned? = allocations.any? || today_plan.rest?
  def ready? = courses.any? && today_planned?

  def thread
    @thread ||= AgentTurn.joins(:agent_conversation)
      .where(agent_conversations: { user_id: owner.id })
      .where("json_extract(view_context, '$.mode') = 'onboarding'")
      .order(id: :desc).limit(THREAD_LIMIT).to_a.reverse
  end

  def active_turn?
    thread.any? { |turn| turn.active? && !turn.expired? }
  end

  # Changes whenever courses, coursework, or today's plan updates, so chat polling refreshes the strip.
  def progress_version
    [
      courses.map { |course| [ course.id, course.updated_at.to_i ] },
      course_summaries.map { |row| [ row.commitments, row.items ] },
      today_plan.revision,
      today_minutes,
      active_turn?
    ].hash.to_s
  end
end
