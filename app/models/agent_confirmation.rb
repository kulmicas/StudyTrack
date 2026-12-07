class AgentConfirmation < ApplicationRecord
  belongs_to :agent_turn
  enum :status, { pending: "pending", confirmed: "confirmed", dismissed: "dismissed" }, validate: true

  def self.state_for(action, arguments)
    case action
    when "archive_course"
      course = record_state(Course.active.find(arguments.fetch("course_id")))
      revision = course.delete("event_id")
      course.delete("brief_md") if course["brief_md"].nil?
      { "course" => course, "event_id" => revision }
    when "drop_commitment", "delete_commitment"
      { "commitment" => record_state(Commitment.find(arguments.fetch("commitment_id"))) }
    when "clear_plan"
      allocations = Allocation.where(study_date: arguments.fetch("study_date")).order(:id)
      { "allocations" => allocations.map { |row| record_state(row) } }
    else
      raise ArgumentError, "Unknown confirmation action."
    end
  end

  def self.record_state(record)
    record.attributes.except("created_at", "updated_at").as_json.merge(
      "event_id" => Event.where(entity_type: record.class.name, entity_id: record.id).maximum(:id)
    )
  end
  private_class_method :record_state
end
