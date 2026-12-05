class CommitmentEvidence < ApplicationRecord
  belongs_to :commitment
  belongs_to :item, optional: true
  belongs_to :submission, class_name: "Commitment", optional: true

  validate :valid_evidence

  def completed?
    submission ? submission.outcome == "met" : item.done?
  end

  private
    def valid_evidence
      errors.add(:commitment, "must be an eligibility gate") unless commitment&.kind == "gate"
      unless item.present? ^ submission.present?
        errors.add(:base, "Choose one source of evidence.")
      end
      if item&.completion_via_commitment?
        errors.add(:item, "must use the shared commitment as evidence")
      end
      if submission && submission.kind == "gate"
        errors.add(:submission, "must be a hand-in or milestone")
      end
    end
end
