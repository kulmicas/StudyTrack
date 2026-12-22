class AgentTurn < ApplicationRecord
  QUEUE_WINDOW = 10.minutes
  # A run gets longer than the runner allows itself, so a slow reply that finishes in time is never
  # written off. Only a run whose process died reaches this.
  RUN_WINDOW = (Agent::Runner::WALL_SECONDS + 30).seconds
  MAX_MESSAGE_LENGTH = 16_000

  self.filter_attributes += %i[message reply view_context]

  belongs_to :agent_conversation
  has_many :agent_confirmations
  delegate :user, to: :agent_conversation

  enum :status, { queued: "queued", running: "running", completed: "completed", failed: "failed" }, validate: true
  scope :active, -> { where(status: %w[queued running]) }
  validates :message, presence: true, length: { maximum: MAX_MESSAGE_LENGTH }

  def active? = queued? || running?
  def onboarding? = view_context["mode"] == "onboarding"

  def actor
    "agent:#{model}"
  end

  def check_in_plan_date
    value = view_context["check_in_plan_date"]
    Date.iso8601(value) if value
  end

  def expired?(now = Time.current)
    (queued? && created_at <= now - QUEUE_WINDOW) || (running? && started_at <= now - RUN_WINDOW)
  end
end
