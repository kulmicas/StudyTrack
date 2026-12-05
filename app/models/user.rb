class User < ApplicationRecord
  has_many :agent_conversations, dependent: :destroy

  encrypts :ai_provider, :ai_model, :ai_api_key, :ai_replan_model, :ai_setup_model

  validates :timezone, presence: true
  validates :rollover_hour, numericality: { only_integer: true, in: 0..23 }
  validate :valid_timezone

  # Whether the assistant can run: a supported provider and model with a key. Otherwise it is off.
  def assistant_ready?
    ai_api_key.present? && Agent::Provider.supported?(ai_provider, ai_model).present?
  end

  def model_for_agent_turn(view_context)
    case view_context.stringify_keys["mode"]
    when "replan"
      ai_replan_model.presence || ai_model
    when "onboarding"
      ai_setup_model.presence || ai_model
    else
      ai_model
    end
  end

  def model_for_what_now
    ai_replan_model.presence || ai_model
  end

  def model_for_course_intake
    ai_setup_model.presence || ai_model
  end

  private
    def valid_timezone
      TZInfo::Timezone.get(timezone) if timezone.present?
    rescue TZInfo::InvalidTimezoneIdentifier
      errors.add(:timezone, "must be an IANA timezone, such as Europe/Helsinki")
    end
end
