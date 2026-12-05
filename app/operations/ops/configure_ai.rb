module Ops
  class ConfigureAi < Command
    def call(owner:, provider:, model:, key:, replan_model: nil, setup_model: nil)
      require_owner!
      previous = owner.slice(:ai_provider, :ai_model, :ai_api_key, :ai_replan_model, :ai_setup_model)
      same_provider = provider.present? && owner.ai_provider == provider
      key = key.to_s.strip.presence || (owner.ai_api_key if same_provider)
      replan_model = owner.ai_replan_model if replan_model.nil? && same_provider
      setup_model = owner.ai_setup_model if setup_model.nil? && same_provider
      replan_model = replan_model.to_s.strip.presence
      setup_model = setup_model.to_s.strip.presence

      if replan_model && !Agent::Provider.supported?(provider, replan_model)
        raise Rejected, "Choose a Fast model from the selected provider."
      end
      if setup_model && !Agent::Provider.supported?(provider, setup_model)
        raise Rejected, "Choose a Course setup model from the selected provider."
      end

      attributes = self.class.checked_attributes(provider:, model:, key:)
      verify_extra_models!(provider:, key:, primary: model,
        extras: [ [ replan_model, "Fast" ], [ setup_model, "Course setup" ] ])

      transaction do
        owner.reload if owner.persisted?
        raise Rejected, "AI settings changed. Reload and try again." unless previous == owner.slice(*previous.keys)

        owner.update!(attributes.merge(ai_replan_model: replan_model, ai_setup_model: setup_model))
      end
    end

    def self.checked_attributes(provider:, model:, key:, required: false)
      return { ai_provider: nil, ai_model: nil, ai_api_key: nil } if !required && [ provider, model, key ].all?(&:blank?)

      unless Agent::Provider.supported?(provider, model) && key.present? && key.bytesize <= 1024
        raise Rejected, "Choose a supported provider and model and enter an API key."
      end

      Agent::Provider.verify!(provider:, model:, key:)
      { ai_provider: provider, ai_model: model, ai_api_key: key }
    rescue Agent::Provider::Unavailable
      raise Rejected, "The provider could not validate these AI settings. Check the model and API key.", cause: nil
    end

    private
      def verify_extra_models!(provider:, key:, primary:, extras:)
        verified = [ primary ]
        extras.each do |extra_model, label|
          next if extra_model.blank? || verified.include?(extra_model)

          begin
            Agent::Provider.verify!(provider:, model: extra_model, key:)
          rescue Agent::Provider::Unavailable
            raise Rejected, "The provider could not validate the #{label} model with this API key.", cause: nil
          end
          verified << extra_model
        end
      end
  end
end
