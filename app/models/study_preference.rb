class StudyPreference < ApplicationRecord
  MAX_ACTIVE = 30
  MAX_LABEL_LENGTH = 240

  scope :active, -> { where(archived_at: nil) }

  normalizes :label, with: ->(value) { value.to_s.gsub(/\s+/, " ").strip }

  validates :label, presence: true, length: { maximum: MAX_LABEL_LENGTH }
end
