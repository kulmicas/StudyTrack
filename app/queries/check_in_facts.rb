# The first agreed plan supplies the comparison. Current selection and recorded activity
# remain available independently, including on days with a provisional plan.
class CheckInFacts
  attr_reader :date, :activity

  def initialize(study_day:, date:, now: Time.current)
    @study_day = study_day
    @today = study_day.date_at(now)
    @date = date
    @activity = DayActivity.new(study_day:, date:, now:)
    @plan = DayPlan.for_date(date)
  end

  def allocations
    @allocations ||= comparison.fetch("allocations").filter_map do |row|
      course = courses[row.fetch("course_id")]
      next unless course

      clocked = activity.minutes_for(course)
      minutes = row.fetch("minutes")
      { course_id: course.id, course: course.name, color: course.color, planned: minutes,
        clocked:, met: clocked >= minutes, nudge: row["nudge"] }
    end
  end

  def planned_items
    @planned_items ||= Item.where(id: comparison.fetch("item_ids")).includes(:commitment, list: :course)
      .order(:position, :id).map do |item|
        completed = item.completion_date(@study_day)
        { id: item.id, list_id: item.list_id, course_id: item.list.course_id, course: item.list.course.name, color: item.list.course.color,
          label: item.label, done: completed.present? && completed <= date }
      end
  end

  def done_outside_plan
    items = Item.where(archived_at: nil, done_on: date).where.not(id: comparison.fetch("item_ids"))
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
  def snapshot
    { study_date: date, planned_minutes:, clocked_minutes:, plan_state: @plan.state(activity:), revision: @plan.revision,
      baseline: @plan.baseline, current_plan: current,
      allocations: allocations.map { |row| row.slice(:course_id, :course, :planned, :clocked, :nudge) },
      planned_items: planned_items.map { |item| item.slice(:id, :course, :label, :done) },
      done_outside_plan:, unplanned_minutes: }.as_json
  end

  private
    def comparison = @plan.baseline || current
    def current = @current ||= (date < @today ? @plan.historical_selection : @plan.selection)
    def courses = @courses ||= Course.where(id: comparison.fetch("allocations").pluck("course_id")).index_by(&:id)
end
