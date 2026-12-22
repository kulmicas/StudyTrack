require "net/http"
require "digest"

module Agent
  # Provider model catalogues for the fuzzy-search picker and token cost estimates.
  # Combines RubyLLM's built-in registry (instant fallback with pricing & context sizes)
  # with live provider /models API fetches cached in Rails.cache.
  class ModelCatalog
    CACHE_TTL = 1.hour
    EXCLUDED_PATTERNS = /embedding|whisper|tts|dall-e|gpt-image|mai-image|imagen|veo|moderation|rerank|babbage|davinci|transcribe|realtime|audio-preview|:batch\z/i

    SUGGESTED = {
      "openrouter" => %w[
        anthropic/claude-sonnet-5.5
        anthropic/claude-haiku-5.5
        deepseek/deepseek-v4.1-flash-1214
        z-ai/glm-5.3
        google/gemini-3.8-flash
        openai/gpt-6.1-terra
      ],
      "anthropic" => %w[claude-sonnet-5-5 claude-haiku-5-5 claude-opus-5-5],
      "openai" => %w[gpt-6.2-sol gpt-6.1-terra gpt-6.2-astra],
      "gemini" => %w[gemini-3.8-flash gemini-4-hydrogen gemini-4-carbon],
      "deepseek" => %w[deepseek-flash deepseek-v4-flash deepseek-v4-pro]
    }.freeze

    Entry = Data.define(:id, :name, :context_window, :input_per_million, :output_per_million,
      :cache_read_per_million, :cache_write_per_million, :reasoning, :tool_calling, :suggested, :created_at) do
      def as_json(*)
        {
          id:, name:, context_window:,
          input_per_million:, output_per_million:,
          reasoning:, tool_calling:, suggested:
        }
      end
    end

    def self.for_provider(provider, api_key: nil, refresh: false, live: true)
      return { models: [], source: "catalog" } unless Provider.known_provider?(provider)

      fallback = fallback_models(provider)
      return { models: sort_entries(fallback.values), source: "catalog" } unless live

      fetched = fetch_live_cached(provider, api_key:, refresh:)
      if fetched&.any?
        merged = merge_entries(fallback, fetched, provider)
        { models: sort_entries(merged.values), source: "live" }
      else
        { models: sort_entries(fallback.values), source: "catalog" }
      end
    end

    def self.metadata_for(provider, model_id)
      return nil if provider.blank? || model_id.blank? || !Provider.known_provider?(provider)

      cached = Rails.cache.read(live_cache_key(provider, nil))
      if cached.is_a?(Hash) && cached[model_id]
        return cached[model_id]
      end

      fallback_models(provider)[model_id] ||
        Entry.new(id: model_id, name: model_id, context_window: nil, input_per_million: nil,
          output_per_million: nil, cache_read_per_million: nil, cache_write_per_million: nil,
          reasoning: false, tool_calling: true, suggested: false, created_at: 0)
    end

    def self.pricing_for(provider, model_id)
      return nil if provider.blank? || model_id.blank?

      entry = metadata_for(provider, model_id)
      # Models newer than the built-in registry have no rates there; OpenRouter publishes them.
      if provider == "openrouter" && entry&.input_per_million.nil?
        entry = fetch_live_cached(provider, api_key: nil, refresh: false)&.fetch(model_id, nil)
      end
      return nil unless entry&.input_per_million && entry&.output_per_million

      {
        input_per_million: entry.input_per_million,
        output_per_million: entry.output_per_million,
        cache_read_per_million: entry.cache_read_per_million,
        cache_write_per_million: entry.cache_write_per_million
      }
    end

    def self.fallback_models(provider)
      @fallback_cache ||= {}
      @fallback_cache[provider] ||= build_fallback(provider)
    end

    def self.build_fallback(provider)
      suggested_ids = SUGGESTED.fetch(provider, []).to_set
      entries = {}
      RubyLLM.models.by_provider(provider).to_a.each do |model|
        next unless chat_model?(model, provider)

        standard = model.pricing.to_h.dig(:text_tokens, :standard) || {}
        caps = Array(model.capabilities).map(&:to_s)
        entries[model.id] = Entry.new(
          id: model.id,
          name: model.name.presence || model.id,
          context_window: model.context_window,
          input_per_million: round_rate(standard[:input_per_million]),
          output_per_million: round_rate(standard[:output_per_million]),
          cache_read_per_million: round_rate(standard[:cache_read_input_per_million]),
          cache_write_per_million: round_rate(standard[:cache_write_input_per_million]),
          reasoning: caps.include?("reasoning"),
          tool_calling: caps.include?("function_calling") || caps.include?("tool_choice"),
          suggested: suggested_ids.include?(model.id),
          created_at: model.created_at&.to_i || 0
        )
      end
      entries
    end

    def self.chat_model?(model, provider)
      return false unless Provider.supported?(provider, model.id)
      return false if model.id.match?(EXCLUDED_PATTERNS)

      outputs = Array(model.modalities&.output).map(&:to_s)
      return false if outputs.any? && !outputs.include?("text")

      model.context_window.to_i.positive? || model.pricing.to_h.dig(:text_tokens, :standard).present?
    end

    def self.fetch_live_cached(provider, api_key:, refresh:)
      return nil if api_key.blank? && provider != "openrouter"

      cache_key = live_cache_key(provider, provider == "openrouter" ? nil : api_key)
      Rails.cache.delete(cache_key) if refresh
      cached = Rails.cache.read(cache_key)
      return cached if cached.is_a?(Hash)

      fresh = fetch_live(provider, api_key:)
      Rails.cache.write(cache_key, fresh, expires_in: CACHE_TTL) if fresh&.any?
      fresh
    rescue StandardError => error
      Rails.logger.info("Agent::ModelCatalog live fetch skipped for #{provider}: #{error.class}")
      nil
    end

    def self.live_cache_key(provider, api_key)
      suffix = api_key.present? ? Digest::SHA256.hexdigest(api_key).first(12) : "public"
      "agent/model_catalog/v1/#{provider}/#{suffix}"
    end

    def self.fetch_live(provider, api_key:)
      case provider
      when "openrouter" then fetch_openrouter(api_key)
      when "openai" then fetch_openai(api_key)
      when "anthropic" then fetch_anthropic(api_key)
      when "gemini" then fetch_gemini(api_key)
      when "deepseek" then fetch_deepseek(api_key)
      end
    end

    def self.fetch_openrouter(api_key)
      headers = { "Accept" => "application/json" }
      headers["Authorization"] = "Bearer #{api_key}" if api_key.present?
      data = get_json("https://openrouter.ai/api/v1/models", headers:)
      suggested = SUGGESTED.fetch("openrouter", []).to_set
      Array(data["data"]).each_with_object({}) do |row, map|
        id = row["id"].to_s
        next if id.empty? || id.match?(EXCLUDED_PATTERNS)

        pricing = row["pricing"] || {}
        params = Array(row["supported_parameters"])
        map[id] = Entry.new(
          id:,
          name: row["name"].to_s.presence || id,
          context_window: row["context_length"]&.to_i&.positive? ? row["context_length"].to_i : nil,
          input_per_million: parse_per_token_rate(pricing["prompt"]),
          output_per_million: parse_per_token_rate(pricing["completion"]),
          cache_read_per_million: parse_per_token_rate(pricing["input_cache_read"]),
          cache_write_per_million: parse_per_token_rate(pricing["input_cache_write"]),
          reasoning: params.include?("reasoning") || params.include?("include_reasoning"),
          tool_calling: params.include?("tools"),
          suggested: suggested.include?(id),
          created_at: row["created"].to_i
        )
      end
    end

    def self.fetch_openai(api_key)
      data = get_json("https://api.openai.com/v1/models", headers: { "Authorization" => "Bearer #{api_key}" })
      suggested = SUGGESTED.fetch("openai", []).to_set
      Array(data["data"]).each_with_object({}) do |row, map|
        id = row["id"].to_s
        next if id.empty? || id.match?(EXCLUDED_PATTERNS)

        map[id] = Entry.new(id:, name: id, context_window: nil, input_per_million: nil, output_per_million: nil,
          cache_read_per_million: nil, cache_write_per_million: nil, reasoning: false, tool_calling: true,
          suggested: suggested.include?(id), created_at: row["created"].to_i)
      end
    end

    def self.fetch_anthropic(api_key)
      data = get_json("https://api.anthropic.com/v1/models?limit=100",
        headers: { "x-api-key" => api_key, "anthropic-version" => "2023-06-01" })
      suggested = SUGGESTED.fetch("anthropic", []).to_set
      Array(data["data"]).each_with_object({}) do |row, map|
        id = row["id"].to_s
        next if id.empty? || id.match?(EXCLUDED_PATTERNS)

        created = begin
          Time.iso8601(row["created_at"].to_s).to_i
        rescue ArgumentError
          0
        end
        map[id] = Entry.new(id:, name: row["display_name"].to_s.presence || id, context_window: nil,
          input_per_million: nil, output_per_million: nil, cache_read_per_million: nil, cache_write_per_million: nil,
          reasoning: false, tool_calling: true, suggested: suggested.include?(id), created_at: created)
      end
    end

    def self.fetch_gemini(api_key)
      data = get_json("https://generativelanguage.googleapis.com/v1beta/models?pageSize=200",
        headers: { "x-goog-api-key" => api_key })
      suggested = SUGGESTED.fetch("gemini", []).to_set
      Array(data["models"]).each_with_object({}) do |row, map|
        methods = Array(row["supportedGenerationMethods"])
        next unless methods.include?("generateContent")

        id = row["name"].to_s.delete_prefix("models/")
        next if id.empty? || id.match?(EXCLUDED_PATTERNS)

        ctx = row["inputTokenLimit"]&.to_i
        map[id] = Entry.new(id:, name: row["displayName"].to_s.presence || id,
          context_window: ctx&.positive? ? ctx : nil, input_per_million: nil, output_per_million: nil,
          cache_read_per_million: nil, cache_write_per_million: nil, reasoning: false, tool_calling: true,
          suggested: suggested.include?(id), created_at: 0)
      end
    end

    def self.fetch_deepseek(api_key)
      data = get_json("https://api.deepseek.com/models", headers: { "Authorization" => "Bearer #{api_key}" })
      suggested = SUGGESTED.fetch("deepseek", []).to_set
      Array(data["data"]).each_with_object({}) do |row, map|
        id = row["id"].to_s
        next if id.empty? || id.match?(EXCLUDED_PATTERNS)

        map[id] = Entry.new(id:, name: id, context_window: nil, input_per_million: nil, output_per_million: nil,
          cache_read_per_million: nil, cache_write_per_million: nil, reasoning: false, tool_calling: true,
          suggested: suggested.include?(id), created_at: row["created"].to_i)
      end
    end

    def self.get_json(url, headers: {})
      uri = URI(url)
      http = Net::HTTP.new(uri.host, uri.port)
      http.use_ssl = uri.scheme == "https"
      http.open_timeout = 5
      http.read_timeout = 8
      request = Net::HTTP::Get.new(uri)
      headers.each { |key, value| request[key] = value }
      response = http.request(request)
      return {} unless response.is_a?(Net::HTTPSuccess)

      JSON.parse(response.body)
    end

    def self.merge_entries(fallback, live, provider)
      suggested = SUGGESTED.fetch(provider, []).to_set
      merged = fallback.dup
      live.each do |id, entry|
        base = fallback[id]
        merged[id] = if base
          Entry.new(
            id:,
            name: entry.name != id ? entry.name : base.name,
            context_window: entry.context_window || base.context_window,
            input_per_million: entry.input_per_million.nil? ? base.input_per_million : entry.input_per_million,
            output_per_million: entry.output_per_million.nil? ? base.output_per_million : entry.output_per_million,
            cache_read_per_million: entry.cache_read_per_million.nil? ? base.cache_read_per_million : entry.cache_read_per_million,
            cache_write_per_million: entry.cache_write_per_million.nil? ? base.cache_write_per_million : entry.cache_write_per_million,
            reasoning: entry.reasoning || base.reasoning,
            tool_calling: entry.tool_calling || base.tool_calling,
            suggested: suggested.include?(id),
            created_at: [ entry.created_at, base.created_at ].max
          )
        else
          entry
        end
      end
      merged
    end

    def self.sort_entries(entries)
      entries.sort_by { |e| [ e.suggested ? 0 : 1, -e.created_at, e.name.downcase ] }
    end

    def self.parse_per_token_rate(value)
      return nil if value.nil? || value.to_s.strip.empty?

      numeric = Float(value.to_s, exception: false)
      return nil unless numeric && numeric >= 0

      round_rate(numeric * 1_000_000.0)
    end

    def self.round_rate(value)
      return nil if value.nil?

      numeric = Float(value, exception: false)
      return nil unless numeric && numeric >= 0

      numeric.round(4)
    end

    private_class_method :build_fallback, :chat_model?, :fetch_live_cached, :live_cache_key, :fetch_live,
      :fetch_openrouter, :fetch_openai, :fetch_anthropic, :fetch_gemini, :fetch_deepseek,
      :get_json, :merge_entries, :sort_entries, :parse_per_token_rate, :round_rate
  end
end
