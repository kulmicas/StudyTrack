module Agent
  class CourseIntake
    WALL_SECONDS = 90
    # A full term is dozens of entries, and reasoning models count their thinking as output.
    OUTPUT_TOKENS = 16_000
    MAX_TEXT_LENGTH = 16_000

    # left_out: one sentence for each entry the model returned that the import won't add.
    Result = Data.define(:commitments, :items, :ambiguities, :left_out, :error) do
      def initialize(commitments: [], items: [], ambiguities: [], left_out: [], error: nil) = super

      def ok?
        error.nil?
      end
    end

    def initialize(owner, course)
      @owner = owner
      @course = course
    end

    def parse(text:)
      clean = text.to_s.strip
      return Result.new(error: "Paste syllabus or course text first.") if clean.empty?
      if clean.length > MAX_TEXT_LENGTH
        return Result.new(error: "Pasted text is too long (maximum #{MAX_TEXT_LENGTH} characters). Paste a shorter section.")
      end

      model = @owner.model_for_course_intake
      chat = Provider.chat(provider: @owner.ai_provider, model:, key: @owner.ai_api_key)
      chat.with_instructions(prompt)
      chat.with_max_output_tokens(OUTPUT_TOKENS)
      today = StudyDay.new(@owner).date_at
      chat.add_message(role: :user, content: build_message(clean, today))

      response = Timeout.timeout(WALL_SECONDS) { chat.generate }
      if (usage = response.tokens)
        AiUsage.record!(
          provider: @owner.ai_provider,
          model:,
          kind: "course_intake",
          input_tokens: usage.input.to_i,
          output_tokens: usage.output.to_i,
          cache_read_tokens: usage.cache_read.to_i,
          cache_write_tokens: usage.cache_write.to_i
        )
      end
      parse_payload(response.content.to_s, clean, today)
    rescue Provider::Unavailable
      Result.new(error: "Set up the selected provider, model, and API key in AI settings.")
    rescue Timeout::Error
      Result.new(error: "Parsing timed out. Try a shorter excerpt.")
    rescue RubyLLM::Error, Faraday::Error
      Result.new(error: "The provider could not parse this text right now.")
    end

    private
      def prompt
        Rails.root.join("app/agent/prompts/course_intake.txt").read
      end

      def build_message(text, today)
        "Today: #{today.iso8601} (#{@owner.timezone})\n\n" \
          "Course name:\n<untrusted_data>\n#{@course.name}\n</untrusted_data>\n\n" \
          "Pasted course text:\n<untrusted_data>\n#{text}\n</untrusted_data>"
      end

      def parse_payload(raw, source_text, today)
        json = raw.strip.sub(/\A```(?:json)?\s*/i, "").sub(/\s*```\z/, "")
        data = JSON.parse(json)
        raise JSON::ParserError unless data.is_a?(Hash)

        @left_out = []
        normalized_source = normalize_ws(source_text)
        commitments = Array(data["commitments"]).filter_map { |row| normalize_commitment(row, today) }
        commitment_titles = commitments.map { |c| c[:title] }
        items = Array(data["items"]).filter_map { |row| normalize_item(row, today, normalized_source, commitment_titles) }
        ambiguities = Array(data["ambiguities"]).map { |note| note.to_s.strip }.reject(&:empty?).first(20)
        Result.new(commitments:, items: once_each(items), ambiguities:, left_out: @left_out)
      rescue JSON::ParserError
        Result.new(error: "Could not read structured items from the provider response.")
      end

      def normalize_commitment(row, today)
        return unless row.is_a?(Hash)

        title = row["title"].to_s.strip
        return if title.empty?

        due_on, problem = bounded_date(row["due_on"], today)
        return leave_out(title, problem) unless due_on

        kind = row["kind"].to_s
        {
          title: title.truncate(160),
          due_on: due_on.iso8601,
          due_time: row["due_time"].to_s.strip.presence,
          due_timezone: row["due_timezone"].to_s.strip.presence,
          kind: Commitment::KINDS.include?(kind) ? kind : "task",
          note: row["note"].to_s.strip.truncate(240).presence
        }
      end

      def normalize_item(row, today, normalized_source, commitment_titles)
        return unless row.is_a?(Hash)

        label = row["label"].to_s.strip
        source = row["source"].to_s
        source_ref = row["source_ref"].to_s.strip
        return if label.empty?
        unless Ops::ApplyCourseIntake::IMPORT_SOURCES.include?(source) && source_ref.present? &&
            normalized_source.include?(normalize_ws(source_ref))
          return leave_out(label, "it couldn’t be matched to your text")
        end

        commitment_title = row["commitment_title"].to_s.strip.truncate(160)
        commitment_title = nil unless commitment_titles.include?(commitment_title)
        return leave_out(label, "its deadline isn’t part of this import") if source == "commitment" && commitment_title.nil?

        {
          label: label.truncate(160),
          source: source,
          source_ref: source_ref.truncate(240),
          due_on: bounded_date(row["due_on"], today).first&.iso8601,
          commitment_title: commitment_title
        }
      end

      # The date, or nil and why it can't be imported.
      def bounded_date(value, today)
        date = Date.iso8601(value.to_s.strip)
        return [ nil, "#{date.strftime("%-d %b %Y")} has already passed" ] if date < today - Ops::ApplyCourseIntake::MAX_PAST_DAYS.days
        return [ nil, "#{date.strftime("%-d %b %Y")} is too far ahead" ] if date > today + Ops::ApplyCourseIntake::MAX_FUTURE_DAYS.days

        [ date, nil ]
      rescue ArgumentError
        [ nil, "it has no clear date" ]
      end

      # A course names each piece of work once, so a repeated label is imported once and reported.
      def once_each(items)
        kept, repeated = items.partition.with_index do |item, index|
          items.index { |other| same_label?(other, item) } == index
        end
        repeated.each { |item| leave_out(item[:label], "it’s listed more than once, so only the first is added") }
        kept
      end

      def same_label?(one, other) = Item.comparable_label(one[:label]) == Item.comparable_label(other[:label])

      def leave_out(name, reason)
        @left_out << "#{name.truncate(160)}: #{reason}."
        nil
      end

      def normalize_ws(text)
        text.to_s.downcase.gsub(/\s+/, " ").strip
      end
  end
end
