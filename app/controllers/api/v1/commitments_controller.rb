module Api
  module V1
    # Create, edit and delete deadlines (commitments). Outcomes have their own endpoint. Delete is
    # for duplicates and mistakes; drop real work the owner stopped pursuing so its history stays.
    class CommitmentsController < BaseController
      before_action -> { require_scope!("coursework:write") }

      FIELDS = { title: :string, due_on: :date, due_time: :text, due_timezone: :text, kind: :string, note: :text }.freeze

      rescue_from Ops::UpsertCommitment::Duplicate do |error|
        render_error("duplicate", error.message, status: :conflict, commitment_id: error.existing.id)
      end

      def create
        fields = body_fields(FIELDS.merge(course_id: :integer))
        require_fields!(fields, :course_id, :title, :due_on)
        key = idempotency_key or return

        idempotent_write(key) do
          commitment = Ops::UpsertCommitment.call(actor: integration_actor, **fields)
          [ 201, write_response("commitment", commitment_data(commitment)) ]
        end
      end

      def update
        cursor = expected_event_id or return
        fields = body_fields(FIELDS)
        key = idempotency_key or return

        idempotent_write(key) do
          commitment = Commitment.find(path_id)
          check_expected_event!(cursor, [ "Commitment", commitment.id ])
          commitment = Ops::UpsertCommitment.call(actor: integration_actor, course_id: commitment.course_id,
            commitment_id: commitment.id, title: commitment.title, due_on: commitment.due_on, **fields)
          [ 200, write_response("commitment", commitment_data(commitment)) ]
        end
      end

      def destroy
        cursor = expected_event_id or return
        key = idempotency_key or return

        idempotent_write(key) do
          commitment = Commitment.find(path_id)
          check_expected_event!(cursor, [ "Commitment", commitment.id ])
          Ops::DeleteCommitment.call(actor: integration_actor, commitment_id: commitment.id)
          [ 200, write_response("deleted", { "type" => "commitment", "id" => commitment.id }) ]
        end
      end
    end
  end
end
