# The day as it stood when the owner looks back: the plan as last changed, judged by PlanResult like
# everywhere else, with the first agreed plan beside it when the two differ.
class CheckInFacts
  attr_reader :date, :activity, :result

  def initialize(study_day:, date:, now: Time.current)
    @study_day = study_day
    @date = date
    @activity = DayActivity.new(study_day:, date:, now:)
    @plan = DayPlan.for_date(date)
    @result = PlanResult.for_date(study_day:, date:, activity:)
  end

  def allocations
    @allocations ||= @plan.allocations.includes(:course).map do |row|
      target = result.target(row.course_id)
      { course_id: row.course_id, course: row.course.name, color: row.course.color, planned: row.minutes,
        clocked: activity.minutes_for(row.course), kept: target&.kept? || false,
        matters_most: target&.matters_most || false, deadline: target&.commitment&.title, nudge: row.nudge }
    end
  end

  def planned_items
    @planned_items ||= Item.where(id: @plan.item_ids).includes(:commitment, list: :course)
      .order(:position, :id).map do |item|
        completed = item.completion_date(@study_day)
        { id: item.id, list_id: item.list_id, course_id: item.list.course_id, course: item.list.course.name, color: item.list.course.color,
          label: item.label, done: completed.present? && completed <= date }
      end
  end

  def done_outside_plan
    items = Item.where(archived_at: nil, done_on: date).where.not(id: @plan.item_ids)
      .joins(:list).merge(List.active).includes(list: :course).order(:id)
    items.map { |item| { id: item.id, course_id: item.list.course_id, course: item.list.course.name, label: item.label } }
  end

  def unplanned_minutes
    planned_ids = allocations.map { |row| row[:course_id] }
    activity.sessions.map(&:course).uniq.reject { |course| planned_ids.include?(course.id) }
      .to_h { |course| [ course.name, activity.minutes_for(course) ] }.select { |_, minutes| minutes.positive? }
  end

  def planned_minutes = allocations.sum { |row| row[:planned] }
  def clocked_minutes = activity.total_minutes

  # The first agreed total, when the day was re-planned to a different one.
  def replanned_from
    @plan.agreed_minutes unless @plan.agreed_minutes == planned_minutes
  end

  def snapshot
    { study_date: date, planned_minutes:, clocked_minutes:, plan_state: @plan.state(activity:), revision: @plan.revision,
      plan_kept: (result.kept? if result.any?), whole_plan_kept: (result.complete? if result.any?),
      first_agreed_plan: @plan.baseline,
      allocations: allocations.map { |row| row.slice(:course_id, :course, :planned, :clocked, :kept, :matters_most, :deadline) },
      planned_items: planned_items.map { |item| item.slice(:id, :course, :label, :done) },
      done_outside_plan:, unplanned_minutes: }.as_json
  end
end
