# A stored response for an integration write sent with an Idempotency-Key header. Keys are scoped
# to the client actor and kept for a day, long enough to cover retries after a timeout.
class ApiIdempotencyKey < ApplicationRecord
  RETENTION = 24.hours
  FORMAT = /\A[A-Za-z0-9][A-Za-z0-9_.:-]{7,127}\z/

  scope :expired, ->(now = Time.current) { where(created_at: ...now - RETENTION) }

  validates :actor, :key, :request_digest, :status, presence: true
end
