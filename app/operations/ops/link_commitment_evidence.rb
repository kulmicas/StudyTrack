module Ops
  class LinkCommitmentEvidence < Command
    def call(commitment_id:, item_id: nil, submission_id: nil)
      raise Rejected, "Choose one source of evidence." unless item_id.present? ^ submission_id.present?

      transaction do
        gate = Commitment.find(commitment_id)
        item = Item.find(item_id) if item_id
        if item && @actor.start_with?("agent:") && !item.sourced?
          raise Rejected, "The assistant can only link sourced items as evidence."
        end
        if item&.completion_via_commitment?
          submission_id = item.commitment_id
          item = nil
        end

        link = gate.evidence_links.find_or_initialize_by(item: item, submission_id: submission_id)
        save(link)
      end
    end
  end
end
