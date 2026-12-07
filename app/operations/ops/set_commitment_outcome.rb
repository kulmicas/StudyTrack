module Ops
  class SetCommitmentOutcome < Command
    def call(commitment_id:, outcome:, confirmed: false)
      confirm_drop!(outcome.presence, confirmed: confirmed)
      transaction do
        commitment = Commitment.find(commitment_id)
        require_owner_or_client! if commitment.kind == "gate" && outcome != "dropped"
        commitment.outcome = outcome.presence
        if commitment.outcome_changed?
          day = StudyDay.new(User.sole) if commitment.outcome == "missed"
          if day && Time.current < commitment.cutoff(day)
            raise Rejected, "The commitment is not due yet."
          end

          commitment.resolved_at = Time.current if commitment.outcome
          commitment.resolved_at = nil unless commitment.outcome
        end
        save(commitment)
      end
    end
  end
end
