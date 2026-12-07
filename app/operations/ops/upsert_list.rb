module Ops
  class UpsertList < Command
    LIST_ATTRIBUTES = %i[ done_means display target_on position ].freeze
    ITEM_ATTRIBUTES = %i[ title group_label due_on note commitment_id position source source_ref completion_via_commitment ].freeze

    # Create or update a list and reconcile its items by label. Done items are
    # never deleted. Omitted open items are archived unless merge_items is set.
    def call(course_id:, items: nil, list_id: nil, name: nil, merge_items: false, **attributes)
      if @actor.start_with?("agent:") && attributes[:display] == "slider"
        raise Rejected, "Choose a supported list display."
      end

      transaction do
        course = Course.find(course_id)
        list = list_id ? course.lists.find(list_id) : course.lists.new
        entries = normalize_entries(items, keep_positions: merge_items) unless items.nil?

        assign_attributes(list, course, name, attributes)
        save(list)
        reconcile(list, entries, merge_items:) unless items.nil?
        list
      end
    end

    private
      def assign_attributes(list, course, name, attributes)
        values = attributes.slice(*LIST_ATTRIBUTES)
        values[:name] = name if name
        values[:position] ||= (course.lists.maximum(:position) || -1) + 1 unless list.persisted?
        list.assign_attributes(values)
      end

      # Positions follow the order sent. When merging into a list, existing items keep their place and
      # new ones go to the end unless a position is given.
      def normalize_entries(items, keep_positions: false)
        entries = Array(items).map do |entry|
          entry.is_a?(Hash) ? entry.to_h.symbolize_keys : { label: entry.to_s }
        end
        labels = entries.map { |entry| entry[:label].to_s.strip }
        raise Rejected, "Every item needs a label." if labels.any?(&:blank?)

        duplicates = labels.tally.select { |_label, count| count > 1 }.keys
        raise Rejected, "Duplicate item labels: #{duplicates.join(', ')}" if duplicates.any?

        entries.each_with_index.map do |entry, index|
          entry = entry.merge(label: labels[index])
          keep_positions ? entry : entry.merge(position: entry[:position] || index)
        end
      end

      def reconcile(list, entries, merge_items:)
        entries.each do |entry|
          attributes = entry.slice(*ITEM_ATTRIBUTES)
          if attributes.key?(:commitment_id)
            attributes[:commitment_id] = resolve_commitment_id(list.course, attributes[:commitment_id])
          end

          item = list.items.find_or_initialize_by(label: entry.fetch(:label))
          attributes[:position] ||= (list.items.maximum(:position) || -1) + 1 if item.new_record?
          if owner_or_client? && item.new_record?
            attributes = { source: "owner", source_ref: entry.fetch(:label) }.merge(attributes)
          end
          item.assign_attributes(attributes.merge(archived_at: nil))
          raise Rejected, "Use the day plan to select items." if entry.key?(:planned_on)
          if item.persisted? && item.will_save_change_to_completion_via_commitment? && item.commitment_evidences.exists?
            raise Rejected, "Preserve the completion source used by existing eligibility evidence."
          end
          if @actor.start_with?("agent:")
            raise Rejected, "Each item needs a material, commitment, or owner source and reference." unless item.sourced?
            raise Rejected, "Use a concrete, checkable item without a time target." unless item.checkable_label?
          end
          item.study_date = StudyDay.new(User.sole).date_at if item.done_on? && User.exists?
          save(item)
        end

        return if merge_items

        labels = entries.map { |entry| entry.fetch(:label) }
        list.items.open.where(planned_on: nil).where.not(label: labels).find_each do |item|
          item.archived_at = Time.current
          save(item)
        end
      end

      def resolve_commitment_id(course, value)
        return nil if value.blank?

        course.commitments.find_by(id: value)&.id ||
          raise(Rejected, "Commitment does not belong to this course.")
      end
  end
end
