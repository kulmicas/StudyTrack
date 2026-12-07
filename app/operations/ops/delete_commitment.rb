module Ops
  # Removes a commitment that should never have existed (a duplicate or a mistake). Real work the
  # owner stops tracking is dropped instead, so its history stays. The owner and integrations can
  # delete; StudyTrack's assistant can only request it, and the owner confirms.
  class DeleteCommitment < Command
    def call(commitment_id:, confirmed: false)
      raise Rejected, "Deleting a commitment requires owner confirmation." unless owner_or_client? || confirmed == true

      transaction do
        commitment = Commitment.find(commitment_id)
        if commitment.items.exists? || commitment.evidence_links.exists? || commitment.qualifications.exists?
          raise Rejected, "Coursework is linked to “#{commitment.title}”. Unlink it before deleting the commitment."
        end

        delete(commitment)
        commitment
      end
    end
  end
end
