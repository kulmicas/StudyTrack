class Event < ApplicationRecord
  belongs_to :agent_turn, optional: true
  belongs_to :reverts_event, class_name: "Event", optional: true
  has_one :reversal, class_name: "Event", foreign_key: :reverts_event_id

  scope :course_intakes, -> { where(entity_type: "Course", op: "apply_course_intake").where.not(operation_id: [ nil, "" ]) }

  scope :by_agent, -> { where("actor LIKE 'agent:%'") }

  validates :actor, :op, :entity_type, :entity_id, presence: true
end
