module Api
  module V1
    # Record what happened to a commitment (met or missed) or tick off a coursework item. Dropping a
    # commitment and confirming eligibility gates stay with the owner in StudyTrack.
    class OutcomesController < BaseController
      before_action -> { require_scope!("commitment:write") }

      def commitment
        cursor = expected_event_id or return
        outcome = request.request_parameters.fetch("outcome", :missing)
        unless outcome.nil? || outcome.in?(%w[met missed])
          return render_error("invalid_request", "outcome must be met, missed or null.", status: :bad_request)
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

      private
        def path_id
          Integer(request.path_parameters[:id].to_s, 10)
        rescue ArgumentError
          raise ActiveRecord::RecordNotFound
        end

        def commitment_data(commitment)
          { "id" => commitment.id, "course_id" => commitment.course_id, "title" => commitment.title,
            "kind" => commitment.kind, "outcome" => commitment.outcome,
            "resolved_at" => commitment.resolved_at&.utc&.iso8601 }
        end

        def item_data(item)
          { "id" => item.id, "label" => item.label, "done" => item.done?,
            "done_on" => item.completion_date(study_day)&.iso8601 }
        end
    end
  end
end
