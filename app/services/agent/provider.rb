module Agent
  class Provider
    PROVIDERS = {
      "openrouter" => "OpenRouter",
      "anthropic" => "Anthropic",
      "openai" => "OpenAI",
      "gemini" => "Gemini",
      "deepseek" => "DeepSeek"
    }.freeze

    CATALOG = {
      "openrouter" => [ "OpenRouter", ModelCatalog::SUGGESTED.fetch("openrouter") ],
      "anthropic" => [ "Anthropic", ModelCatalog::SUGGESTED.fetch("anthropic") ],
      "openai" => [ "OpenAI", ModelCatalog::SUGGESTED.fetch("openai") ],
      "gemini" => [ "Gemini", ModelCatalog::SUGGESTED.fetch("gemini") ],
      "deepseek" => [ "DeepSeek", ModelCatalog::SUGGESTED.fetch("deepseek") ]
    }.freeze

    MODEL_ID_PATTERN = /\A[a-zA-Z0-9._:\/-]{2,160}\z/
    OPENROUTER_MODEL_PATTERN = /\A[a-zA-Z0-9._-]+\/[a-zA-Z0-9._:\/-]{1,140}\z/
    DIRECT_MODEL_PATTERN = /\A[a-zA-Z0-9._:-]{2,160}\z/

    class Unavailable < StandardError; end

    def self.known_provider?(provider)
      PROVIDERS.key?(provider.to_s)
    end

    def self.supported?(provider, model)
      return false unless known_provider?(provider) && model.is_a?(String)

      pattern = provider.to_s == "openrouter" ? OPENROUTER_MODEL_PATTERN : DIRECT_MODEL_PATTERN
      model.match?(pattern)
    end

    def self.chat(provider:, model:, key:)
      raise Unavailable unless key.present? && supported?(provider, model)

      context = RubyLLM.context do |config|
        config.public_send("#{provider}_api_key=", key)
        config.logger = Logger.new(File::NULL)
        config.log_bodies = false
        config.log_stream_debug = false
        config.max_retries = 0
        config.request_timeout = 20
      end
      protocol = :chat_completions if provider.in?(%w[openai openrouter deepseek])
      chat = context.chat(model: model, provider: provider, protocol: protocol, assume_model_exists: true)
      chat.with_thinking(effort: :minimal) if provider == "openai" && model.start_with?("gpt-5")
      chat.with_provider_options(reasoning: { enabled: false }) if provider == "openrouter" && model.start_with?("deepseek/")
      chat.with_provider_options(reasoning: { effort: "low" }) if provider == "openrouter" && model.start_with?("z-ai/")
      chat.with_provider_options(thinking: { type: "disabled" }) if provider == "deepseek"
      chat
    rescue RubyLLM::Error, Faraday::Error
      raise Unavailable, cause: nil
    end

    def self.verify!(provider:, model:, key:)
      Timeout.timeout(25) do
        chat(provider:, model:, key:).with_max_output_tokens(32).ask("Reply OK.")
      end
    rescue RubyLLM::Error, Faraday::Error, Timeout::Error
      raise Unavailable, cause: nil
    end
  end
end
