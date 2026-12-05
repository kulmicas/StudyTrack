class AgentConversation < ApplicationRecord
  KINDS = %w[chat onboarding check_in replan course].freeze
  KIND_LABELS = {
    "chat" => "Chat",
    "onboarding" => "Setup",
    "check_in" => "Check-in",
    "replan" => "Re-plan",
    "course" => "Course"
  }.freeze

  belongs_to :user
  has_many :agent_turns, dependent: :destroy

  validates :kind, inclusion: { in: KINDS }

  scope :recent, -> { order(updated_at: :desc, id: :desc) }

  def display_title
    title.presence || agent_turns.order(:id).pick(:message)&.lines&.first&.strip&.truncate(56) || "New conversation"
  end

  def kind_label
    KIND_LABELS.fetch(kind, "Chat")
  end
end
