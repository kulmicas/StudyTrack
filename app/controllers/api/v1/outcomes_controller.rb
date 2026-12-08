module Api
  module V1
    # Record what happened to a commitment (met, missed or dropped; eligibility gates included) and
    # tick off coursework: one item, or several labels in a list at once. Ticking off needs only
    # items:write (a widget's checkbox); commitment:write covers it too.
    class OutcomesController < BaseController
      before_action -> { require_scope!("commitment:write") }, only: :commitment
      before_action -> { require_scope!("items:write", "commitment:write") }, except: :commitment

      def commitment
        cursor = expected_event_id
        outcome = request.request_parameters.fetch("outcome", :missing)
        raise InvalidField, "outcome must be met, missed, dropped or null." unless outcome.nil? || outcome.in?(Commitment::OUTCOMES)

        idempotent_write do
          commitment = Commitment.find(path_id)
          check_expected_event!(cursor, commitment)
          commitment = Ops::SetCommitmentOutcome.call(actor: integration_actor, commitment_id: commitment.id, outcome:)
          [ 200, write_response("commitment", commitment_data(commitment)) ]
        end
      end

      def item
        cursor = expected_event_id
        done = request.request_parameters["done"]
        raise InvalidField, "done must be true or false." unless done == true || done == false

        idempotent_write do
          item = Item.find(path_id)
          check_expected_event!(cursor, item, (item.commitment if item.completion_via_commitment?))
          item = Ops::MarkItems.call(actor: integration_actor, item_id: item.id, done:, today: study_day.date_at)
          [ 200, write_response("item", item_data(item)) ]
        end
      end

      def list
        cursor = expected_event_id
        fields = body_fields(labels: :array, done_on: :nullable_date)
        labels = fields[:labels]
        unless labels.is_a?(Array) && labels.size.between?(1, 200) && labels.all?(String) && fields.key?(:done_on)
          raise InvalidField, "Send labels (1–200 item labels) and done_on (an ISO date, or null to reopen)."
        end

        idempotent_write do
          list = List.active.find(path_id)
          check_expected_event!(cursor, list, *list.items.where(label: labels))
          items = Ops::MarkItems.call(actor: integration_actor, list_id: list.id, labels:, done_on: fields[:done_on],
            today: study_day.date_at)
          [ 200, write_response("items", items.map { |item| item_data(item) }) ]
        end
      end
    end
  end
end
