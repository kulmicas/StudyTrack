class DayPlansController < ApplicationController
  layout "app"

  MESSAGE = "Check the plan values and try again."

  before_action :load_plan

  def edit
  end

  def update
    entries = submitted_allocations
    # The form always sends this field; without it the current choice stays.
    @matters_most = params.key?(:matters_most) ? Integer(params[:matters_most].to_s, exception: false) : :keep
    item_ids = params[:item_ids]
    raise Ops::Command::Rejected, MESSAGE unless item_ids.nil? || item_ids.is_a?(Array)

    decision = params[:decision].presence
    if decision == "rest"
      entries = []
      item_ids = nil
    end
    item_ids = item_ids&.reject(&:blank?)&.map { |id| Integer(id.to_s, exception: false) }

    result = Ops::ReplanDay.call(actor: "owner", study_date: @date, entries:,
      operation_id: params[:operation_id], expected_revision: Integer(params[:expected_revision].to_s, exception: false),
      item_ids:, decision:, matters_most: @matters_most)
    remaining = result.fetch("remaining").select { |row| row["target_changed"] }.map do |row|
      "#{row['course']} · #{row['recorded']} min recorded · #{row['before']} → #{row['after']} min remaining"
    end
    broadcast_today
    redirect_to root_path, notice: [ "Plan saved.", *remaining ].join(" "), status: :see_other
  rescue ActiveRecord::RecordInvalid, Ops::Command::Rejected => error
    if error.is_a?(Ops::ReplanDay::Conflict)
      load_plan
    else
      @entries.merge!(entries.index_by { |entry| entry[:course_id] }) if entries
      @selected_ids = item_ids if item_ids.is_a?(Array)
    end
    flash.now.alert = error.message
    render :edit, status: :unprocessable_entity
  end

  private
    def load_plan
      study_day = StudyDay.new(Current.user)
      today = study_day.date_at
      @date = [ today, today + 1 ].find { |date| date.iso8601 == params[:study_date] }
      return redirect_to(root_path, alert: "Choose today or tomorrow to edit a plan.", status: :see_other) unless @date

      @plan = DayPlan.for_date(@date)
      @activity = DayActivity.new(study_day:, date: @date)
      @result = PlanResult.for_date(study_day:, date: @date, activity: @activity)
      @week = StudyWeek.new(study_day:, date: @date)
      @operation_id = SecureRandom.uuid
      @selected_ids = @plan.items.ids
      selected = @plan.items
      available = Item.open.where(planned_on: nil).or(Item.open.where(planned_on: ...today))
      @plan_items = Item.where(id: selected.reorder(nil).select(:id)).or(Item.where(id: available.reorder(nil).select(:id)))
        .joins(list: :course).merge(List.active).merge(Course.active).includes(list: :course).reorder(:id).to_a
      # Retain selected items from archived courses even though they are not new options.
      @hidden_selection = @selected_ids - @plan_items.map(&:id)
      allocations = @plan.allocations.index_by(&:course_id)
      @entries = allocations.transform_values { |allocation| allocation.slice(:minutes, :nudge, :commitment_id) }
      @courses = Course.active.or(Course.where(id: allocations.keys)).order(:name)
      focus = @plan.check_in_focus
      @matters_most = focus&.focus_course_id || @plan.priority_course_id
      @deadlines = Commitment.where(course: @courses).upcoming.by_cutoff(study_day)
        .reject { |deadline| deadline.overdue?(study_day) && allocations[deadline.course_id]&.commitment_id != deadline.id }
        .group_by(&:course_id)
    end

    # Browsers submit repeated fields as an array, but a hash keyed by the
    # field index is also possible. Reject anything else with the form so
    # malformed input never raises.
    def submitted_allocations
      allocation_entries.map do |entry|
        attributes = permitted_entry(entry)
        course_id = Integer(attributes[:course_id], exception: false)
        raise Ops::Command::Rejected, MESSAGE unless course_id

        entry = attributes.slice(:nudge).transform_values(&:presence).merge(course_id:, minutes: attributes[:minutes].presence)
        entry[:commitment_id] = Integer(attributes[:commitment_id].to_s, exception: false) if attributes.key?(:commitment_id)
        entry
      end
    end

    def permitted_entry(entry)
      raise Ops::Command::Rejected, MESSAGE unless entry.respond_to?(:permit)

      submitted = %i[ course_id minutes nudge commitment_id ].to_h { |key| [ key, entry[key] ] }
      raise Ops::Command::Rejected, MESSAGE unless submitted.values.all? { |value| scalar?(value) }

      entry.permit(:course_id, :minutes, :nudge, :commitment_id).to_h.symbolize_keys
    end

    def allocation_entries
      allocations = params[:allocations]
      return [] if allocations.blank?
      return allocations if allocations.is_a?(Array)
      return allocations.values if allocations.respond_to?(:values)

      raise Ops::Command::Rejected, MESSAGE
    end

    def scalar?(value)
      value.nil? || value.is_a?(String) || value.is_a?(Numeric)
    end
end
