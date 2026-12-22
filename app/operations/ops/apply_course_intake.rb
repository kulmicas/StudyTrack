module Ops
  class ApplyCourseIntake < Command
    IMPORT_SOURCES = %w[material commitment].freeze
    MAX_COMMITMENTS = 25
    MAX_ITEMS = 50
    MAX_PAST_DAYS = 7
    MAX_FUTURE_DAYS = 730

    def call(course_id:, operation_id:, commitments: [], items: [], source_text: nil)
      validate_request!(operation_id, commitments, items, source_text)
      @operation_id = operation_id
      request = [ course_id, commitments, items ].as_json

      transaction do
        prior = Event.find_by(operation_id:, entity_type: "Course", op: "apply_course_intake")
        return replay(prior, request) if prior
        raise Rejected, "This operation ID was already used for a different edit." if Event.where(operation_id:).exists?

        course = Course.active.find_by(id: course_id)
        raise Rejected, "Choose an active course." unless course

        today = StudyDay.new(User.sole).date_at
        normalized_source = normalize_ws(source_text) if source_text.present?
        by_title = find_or_create_commitments(course, commitments, today)
        created_commitments = by_title.values.flatten.select(&:previously_new_record?)
        created_items = create_items(course, items, by_title, today, normalized_source)
        if created_commitments.empty? && created_items.empty?
          raise Rejected, "Everything in this import is already in #{course.name}."
        end

        result = {
          "course_id" => course.id,
          "commitment_ids" => created_commitments.map(&:id),
          "item_ids" => created_items.map(&:id)
        }
        Event.create!(
          actor: @actor,
          op: "apply_course_intake",
          entity_type: "Course",
          entity_id: course.id,
          before: nil,
          after: result,
          agent_turn: Current.agent_turn,
          operation_id: @operation_id,
          operation_data: { request:, result: }
        )
        result
      end
    rescue ActiveRecord::RecordInvalid => error
      raise Rejected, error.record.errors.full_messages.to_sentence
    end

    private
      def validate_request!(id, commitments, items, source_text)
        unless id.is_a?(String) && id.match?(/\A[\w-]{1,100}\z/)
          raise Rejected, "A valid operation ID is required."
        end
        unless commitments.is_a?(Array) && items.is_a?(Array) && (commitments.any? || items.any?)
          raise Rejected, "Provide at least one commitment or sourced item to import."
        end
        unless commitments.all? { |entry| entry.is_a?(Hash) } && items.all? { |entry| entry.is_a?(Hash) }
          raise Rejected, "Each commitment and item entry must be a structured hash."
        end
        if commitments.size > MAX_COMMITMENTS || items.size > MAX_ITEMS
          raise Rejected, "Import at most #{MAX_COMMITMENTS} commitments and #{MAX_ITEMS} items at once."
        end
        if items.any? && agent? && source_text.to_s.strip.empty?
          raise Rejected, "Provide the pasted source text to ground imported items."
        end
      end

      def replay(event, request)
        unless event.actor == @actor && event.operation_data.fetch("request") == request
          raise Rejected, "This operation ID was already used for a different import."
        end

        event.operation_data.fetch("result")
      end

      # Importing the same syllabus again reuses the deadlines it already added.
      def find_or_create_commitments(course, entries, today)
        entries.map(&:symbolize_keys).group_by { |attrs| attrs[:title].to_s.strip }.transform_values do |rows|
          rows.map do |attrs|
            due_on = parse_bounded_date!(attrs[:due_on], today, required: true)
            course.commitments.matching(title: attrs[:title], due_on:) || save(course.commitments.new(
              title: attrs[:title],
              due_on: due_on,
              due_time: attrs[:due_time],
              due_timezone: attrs[:due_timezone],
              kind: attrs[:kind].presence || "task",
              note: attrs[:note]
            ))
          end
        end
      end

      def create_items(course, entries, by_title, today, normalized_source)
        return [] if entries.empty?

        list = course.lists.active.order(:position, :id).first
        unless list
          list = course.lists.new(name: "Work", display: "checklist", position: 0)
          save(list)
        end
        next_position = (list.items.maximum(:position) || -1) + 1
        on_record = course.coursework_labels

        entries.filter_map do |entry|
          attrs = entry.symbolize_keys
          next unless on_record.add?(Item.comparable_label(attrs[:label]))

          source = attrs[:source].to_s
          source_ref = attrs[:source_ref].to_s.strip
          unless source.in?(IMPORT_SOURCES) && source_ref.present?
            raise Rejected, "Every imported item must include a material or commitment source reference."
          end
          if normalized_source && !normalized_source.include?(normalize_ws(source_ref))
            raise Rejected, "Each imported item's source_ref must appear in the pasted source text."
          end

          commitment = resolve_commitment(course, by_title, attrs)
          if source == "commitment" && commitment.nil?
            raise Rejected, "Commitment-sourced items must link to a commitment in this course."
          end

          due_on = parse_bounded_date!(attrs[:due_on], today, required: false)
          item = list.items.new(
            label: attrs[:label],
            title: attrs[:title],
            due_on: due_on,
            source: source,
            source_ref: source_ref,
            commitment: commitment,
            position: next_position
          )
          raise Rejected, "Imported items must be concrete and checkable." unless item.checkable_label?

          next_position += 1
          save(item)
        end
      end

      def resolve_commitment(course, by_title, attrs)
        return course.commitments.find_by(id: attrs[:commitment_id]) if attrs[:commitment_id].present?
        return by_title[attrs[:commitment_title].to_s.strip]&.last if attrs[:commitment_title].present?

        nil
      end

      def parse_bounded_date!(value, today, required:)
        if value.nil? || value.to_s.strip.empty?
          raise Rejected, "A valid due date is required." if required
          return nil
        end

        date = value.is_a?(Date) ? value : Date.iso8601(value.to_s.strip)
        unless date.between?(today - MAX_PAST_DAYS.days, today + MAX_FUTURE_DAYS.days)
          raise Rejected, "Imported dates must fall within a realistic course window."
        end
        date
      rescue ArgumentError
        raise Rejected, "Use ISO dates (YYYY-MM-DD) for imported due dates."
      end

      def normalize_ws(text)
        text.to_s.downcase.gsub(/\s+/, " ").strip
      end
  end
end
