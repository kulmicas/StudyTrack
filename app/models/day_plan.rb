# What the owner set out to do on one study day: time per course (allocations), the work chosen for it
# and, when one course stands out, the one that matters most. PlanResult judges how it turned out.
#
# Item#planned_on says when an unfinished item will be done next, and moves with it. item_ids is what
# this day chose, and stays when the item moves on, so an unfinished day never looks finished later.
class DayPlan < ApplicationRecord
  belongs_to :priority_course, class_name: "Course", optional: true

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
    { "allocations" => allocations.map { |row| row.slice(:course_id, :minutes, :nudge, :commitment_id) },
      "item_ids" => items.ids, "priority_course_id" => priority_course_id }
  end

  # Courses the day asks something of: they have time or chosen work.
  def target_course_ids
    allocations.where("minutes > 0").pluck(:course_id) | items.pluck("lists.course_id")
  end

  # The owner's evening answer to "What matters most", when it is newer than this plan.
  def check_in_focus
    check_in = CheckIn.for_date(study_date - 1)
    check_in if check_in&.focus_course_id && (new_record? || check_in.updated_at > updated_at)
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
    when "agreed" then revised? ? "Revised plan" : "Agreed plan"
    when "provisional" then "Provisional plan"
    when "manual" then "Manual study · no agreed plan"
    else "No plan yet"
    end
  end

  # Whether the plan differs from the first agreed one. Older baselines record fewer facts.
  def revised?
    current = selection.merge("item_ids" => item_ids)
    first = baseline.fetch("allocations")
    keys = first.first&.keys || []
    current["allocations"].map { |row| row.slice(*keys) } != first ||
      baseline.except("allocations").any? { |key, value| current[key] != value }
  end

  def agreed_minutes = baseline&.fetch("allocations")&.sum { |row| row.fetch("minutes") }
end
