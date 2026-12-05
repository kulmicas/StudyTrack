module Agent
  class WhatNow
    WALL_SECONDS = 20
    OUTPUT_TOKENS = 220
    MAX_AVOID = 5
    MAX_NOTE_LENGTH = 280
    MAX_AVOID_LENGTH = 240

    Result = Data.define(:text, :error) do
      def ok?
        error.nil? && text.present?
      end
    end

    def initialize(owner)
      @owner = owner
    end

    def call(minutes: nil, note: nil, avoid: [])
      chat = Provider.chat(provider: @owner.ai_provider, model: @owner.model_for_what_now, key: @owner.ai_api_key)
      chat.with_instructions(prompt)
      chat.with_max_output_tokens(OUTPUT_TOKENS)
      chat.add_message(role: :user, content: build_message(minutes:, note:, avoid:))

      response = Timeout.timeout(WALL_SECONDS) { chat.generate }
      text = response.content.to_s.strip
      return Result.new(text: nil, error: "No suggestion was returned. Try again.") if text.empty?

      Result.new(text:, error: nil)
    rescue Provider::Unavailable
      Result.new(text: nil, error: "Set up the selected provider, model, and API key in AI settings.")
    rescue Timeout::Error
      Result.new(text: nil, error: "The suggestion timed out. Try again.")
    rescue RubyLLM::Error, Faraday::Error
      Result.new(text: nil, error: "The provider could not answer right now. Check AI settings and try again.")
    end

    private
      def prompt
        Rails.root.join("app/agent/prompts/what_now.txt").read
      end

      def build_message(minutes:, note:, avoid:)
        context = ViewContext.new(@owner).planning
        parts = [ "Current StudyTrack context (JSON):\n#{context.to_json}" ]
        external_context = ExternalContext.prompt_section
        parts << external_context if external_context
        parsed_minutes = parse_minutes(minutes)
        parts << "Available time right now: #{parsed_minutes} minutes." if parsed_minutes
        clean_note = note.to_s.strip.truncate(MAX_NOTE_LENGTH)
        parts << "Owner note:\n<untrusted_data>\n#{clean_note}\n</untrusted_data>" if clean_note.present?
        prior = Array(avoid).first(MAX_AVOID).map { |entry| entry.to_s.strip.truncate(MAX_AVOID_LENGTH) }.reject(&:empty?)
        if prior.any?
          parts << "Avoid repeating these earlier suggestions:\n<untrusted_data>\n#{prior.map { |s| "- #{s}" }.join("\n")}\n</untrusted_data>"
        end
        parts.join("\n\n")
      end

      def parse_minutes(value)
        int = Integer(value, exception: false)
        int if int && int.positive? && int <= 720
      end
  end
end
