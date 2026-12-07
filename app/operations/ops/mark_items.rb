module Ops
  class MarkItems < Command
    # Set or clear the only completion fact, done_on, for items in one list.
    def call(list_id: nil, labels: [], done_on: nil, item_id: nil, done: nil, today:)
      if item_id
        require_owner_or_client!
        return set_item(item_id, done, today)
      end

      done_on = parse_done_on(done_on)
      transaction do
        list = List.find(list_id)
        items = resolve_items(list, labels)
        items.each do |item|
          if @actor.start_with?("agent:") && (done_on.nil? || item.done? && item.done_on != done_on)
            raise Rejected, "The assistant can record completion without changing existing completion dates."
          end

          if item.completion_via_commitment?
            raise Rejected, "Record the submission on its commitment." if @actor.start_with?("agent:")

            complete_commitment(item, done_on.present?)
            next
          end
          item.done_on = done_on
          item.study_date = today
          save(item)
        end
        items
      end
    end

    private
      # Explicit UI actions address one item. Decide the result inside the
      # transaction so a stale click cannot resurrect archived work or rewrite
      # the date on an item that was already ticked.
      def set_item(item_id, done, today)
        transaction do
          item = Item.find(item_id)
          raise Rejected, "This item has been archived." if item.archived_at

          completed = done.nil? ? !item.done? : ActiveModel::Type::Boolean.new.cast(done)
          return complete_commitment(item, completed) if item.completion_via_commitment?

          item.done_on = item.done? ? item.done_on : today if completed
          item.done_on = nil unless completed
          item.study_date = today
          save(item)
        end
      end

      def complete_commitment(item, done)
        commitment = item.commitment
        if commitment.outcome.in?(%w[missed dropped])
          raise Rejected, "Review the recorded outcome on the commitment."
        end

        SetCommitmentOutcome.call(actor: @actor, commitment_id: commitment.id, outcome: ("met" if done))
        item.reload
      end

      # nil clears completion. Any other value must be a real date; otherwise a
      # typo would cast to nil and silently untick the item.
      def parse_done_on(value)
        case value
        when nil then nil
        when Date then value
        when Time, ActiveSupport::TimeWithZone then value.to_date
        else Date.parse(value.to_s)
        end
      rescue Date::Error
        raise Rejected, "Invalid completion date: #{value.inspect}"
      end

      def resolve_items(list, labels)
        labels = Array(labels).map { |label| label.to_s.strip }.reject(&:blank?)
        items = list.items.where(label: labels).to_a
        missing = labels - items.map(&:label)
        raise Rejected, "Unknown item labels: #{missing.join(', ')}" if missing.any?
        raise Rejected, "One or more items have been archived." if items.any?(&:archived_at)

        items
      end
  end
end
