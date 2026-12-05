class IntegrationToken < ApplicationRecord
  SCOPES = %w[read timer context:write].freeze
  NAME_PATTERN = /\A[a-zA-Z0-9][a-zA-Z0-9_-]{0,63}\z/
  TOKEN_PATTERN = /\Ast_[a-zA-Z0-9_-]{43}\z/

  normalizes :name, with: ->(name) { name.strip }

  validates :name, format: { with: NAME_PATTERN, message: "must use 1–64 letters, numbers, hyphens, or underscores and start with a letter or number" },
    uniqueness: true
  validates :token_digest, presence: true
  validate :validate_scopes

  def self.authenticate(raw)
    return unless raw.is_a?(String) && raw.ascii_only? && TOKEN_PATTERN.match?(raw)

    find_by(token_digest: digest(raw))
  end

  def self.digest(raw)
    Digest::SHA256.hexdigest(raw)
  end

  def scope?(scope)
    scopes.include?(scope.to_s)
  end

  private
    def validate_scopes
      unless scopes.is_a?(Array) && scopes.any? && (scopes - SCOPES).empty?
        errors.add(:scopes, "must include at least one supported permission")
      end
    end
end
