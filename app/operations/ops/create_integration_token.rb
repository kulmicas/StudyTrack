module Ops
  class CreateIntegrationToken < Command
    def call(name:, scopes:)
      require_owner!
      raw = "st_#{SecureRandom.urlsafe_base64(32)}"
      transaction do
        token = IntegrationToken.new(name:, scopes: Array(scopes).uniq, token_digest: IntegrationToken.digest(raw))
        save(token)
      end
      raw
    end
  end
end
