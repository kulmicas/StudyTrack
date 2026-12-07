module Api
  module V1
    # Record what happened to a commitment (met, missed or dropped; eligibility gates included) and
    # tick off coursework: one item, or several labels in a list at once.
    class OutcomesController < BaseController
      before_action -> { require_scope!("commitment:write") }

      def commitment
        cursor = expected_event_id or return
        outcome = request.request_parameters.fetch("outcome", :missing)
        unless outcome.nil? || outcome.in?(Commitment::OUTCOMES)
          return render_error("invalid_request", "outcome must be met, missed, dropped or null.", status: :bad_request)
        end
        key = idempotency_key or return

        idempotent_write(key) do
          commitment = Commitment.find(path_id)
          check_expected_event!(cursor, [ "Commitment", commitment.id ])
          commitment = Ops::SetCommitmentOutcome.call(actor: integration_actor, commitment_id: commitment.id, outcome:)
          [ 200, write_response("commitment", commitment_data(commitment)) ]
        end
      end

      def item
        cursor = expected_event_id or return
        done = request.request_parameters["done"]
        unless done == true || done == false
          return render_error("invalid_request", "done must be true or false.", status: :bad_request)
        end
        key = idempotency_key or return

        idempotent_write(key) do
          item = Item.find(path_id)
          check_expected_event!(cursor, [ "Item", item.id ], [ "Commitment", (item.commitment_id if item.completion_via_commitment?) ])
          item = Ops::MarkItems.call(actor: integration_actor, item_id: item.id, done:, today: study_day.date_at)
          [ 200, write_response("item", item_data(item)) ]
        end
      end

      def list
        cursor = expected_event_id or return
        fields = body_fields(labels: :array, done_on: :nullable_date)
        labels = fields[:labels]
        unless labels.is_a?(Array) && labels.size.between?(1, 200) && labels.all?(String) && fields.key?(:done_on)
          return render_error("invalid_request", "Send labels (1–200 item labels) and done_on (an ISO date, or null to reopen).",
            status: :bad_request)
        end
        key = idempotency_key or return

        idempotent_write(key) do
          list = List.active.find(path_id)
          check_expected_event!(cursor, [ "List", list.id ], *list.items.where(label: labels).ids.map { |id| [ "Item", id ] })
          items = Ops::MarkItems.call(actor: integration_actor, list_id: list.id, labels:, done_on: fields[:done_on],
            today: study_day.date_at)
          [ 200, write_response("items", items.map { |item| item_data(item.reload) }) ]
        end
      end
    end
  end
end
