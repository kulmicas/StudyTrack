class ExternalContextFeed < ApplicationRecord
  MAX_ACTIVE = 8
  MAX_BYTES = 2_048
  TTL_RANGE = 60..604_800
  NAME_FORMAT = /\A[a-z0-9][a-z0-9-]{0,47}\z/

  scope :active, ->(at = Time.current) { where("expires_at > ?", at) }
  scope :expired, ->(at = Time.current) { where(expires_at: ..at) }
  scope :recent_first, -> { order(updated_at: :desc, id: :desc) }

  validates :actor, :expires_at, presence: true
  validates :name, format: { with: NAME_FORMAT }
  validate :validate_content

  private
    def validate_content
      return if content.present? && content.bytesize <= MAX_BYTES

      errors.add(:content, "must have text and be at most #{MAX_BYTES} bytes")
    end
end
