module Ops
  class UpsertCommitment < Command
    # Raised for a second commitment with the same course, title and date. Carries the existing one.
    class Duplicate < Rejected
      attr_reader :existing

      def initialize(message, existing)
        @existing = existing
        super(message)
      end
    end

    COMMITMENT_ATTRIBUTES = %i[ due_time due_timezone outcome note kind ].freeze

    def call(course_id:, title:, due_on:, commitment_id: nil, confirmed: false, **attributes)
      confirm_drop!(attributes[:outcome].presence, confirmed: confirmed)
      transaction do
        course = Course.find(course_id)
        reject_duplicate!(course, title, due_on) unless commitment_id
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

    private
      # A re-pasted syllabus must update the existing deadline, not add a second copy of it.
      def reject_duplicate!(course, title, due_on)
        existing = course.commitments.where(due_on:).find { |commitment| same_title?(commitment.title, title) }
        return unless existing

        raise Duplicate.new("#{course.name} already has “#{existing.title}” due #{existing.due_on.iso8601} " \
          "(commitment_id #{existing.id}). Update that commitment by ID instead of creating a duplicate.", existing)
      end

      def same_title?(left, right)
        left.to_s.squish.casecmp?(right.to_s.squish)
      end
  end
end
