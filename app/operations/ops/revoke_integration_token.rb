module Ops
  class RevokeIntegrationToken < Command
    def call(id:)
      require_owner!
      transaction do
        token = IntegrationToken.find_by(id:)
        delete(token) if token
      end
    end
  end
end
