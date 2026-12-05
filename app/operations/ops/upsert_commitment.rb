module Ops
  class UpsertCommitment < Command
    COMMITMENT_ATTRIBUTES = %i[ due_time due_timezone outcome note kind ].freeze

    def call(course_id:, title:, due_on:, commitment_id: nil, confirmed: false, **attributes)
      confirm_drop!(attributes[:outcome].presence, confirmed: confirmed)
      transaction do
        course = Course.find(course_id)
        commitment = commitment_id ? course.commitments.find(commitment_id) : course.commitments.new
        commitment.assign_attributes(attributes.slice(*COMMITMENT_ATTRIBUTES).except(:outcome).merge(title: title, due_on: due_on))
        save(commitment)
        if attributes.key?(:outcome)
          commitment = SetCommitmentOutcome.call(actor: @actor, commitment_id: commitment.id,
            outcome: attributes[:outcome], confirmed:)
        end
        commitment
      end
    end
  end
end
