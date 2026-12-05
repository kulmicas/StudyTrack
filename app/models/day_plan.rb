class DayPlan < ApplicationRecord
  validates :study_date, presence: true, uniqueness: true

  def self.for_date(date)
    find_or_initialize_by(study_date: date)
  end

  def allocations
    Allocation.where(study_date:).order(:course_id)
  end

  def items
    Item.planned_on(study_date).joins(:list).merge(List.active).reorder(:id)
  end

  def selection
    { "allocations" => allocations.map { |row| row.slice(:course_id, :minutes, :nudge) },
      "item_ids" => items.ids }
  end

  def historical_selection
    return selection unless persisted?

    result = Event.where(entity_type: "DayPlan", entity_id: id).order(:id).last&.operation_data&.fetch("result", nil)
    result ? result.slice("allocations", "item_ids") : selection
  end

  def state(activity: nil)
    return "rest" if rest?
    return "agreed" if baseline
    return "provisional" if allocations.exists? || items.exists?
    return "manual" if activity&.sessions&.any?

    "unplanned"
  end

  def label(activity: nil)
    case state(activity:)
    when "rest" then "Rest day"
    when "agreed" then baseline == selection ? "Agreed plan" : "Revised plan"
    when "provisional" then "Provisional plan"
    when "manual" then "Manual study · no agreed plan"
    else "No plan yet"
    end
  end
end
