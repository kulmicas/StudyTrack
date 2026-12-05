# Single-owner private app: network access (Tailscale or localhost) is the gate, so every request
# loads the sole owner once setup has completed and otherwise redirects to /setup.
module Authentication
  extend ActiveSupport::Concern

  included do
    before_action :require_setup
  end

  private
    def require_setup
      Current.user = User.first
      setup_required unless Current.user
    end

    def setup_required
      redirect_to setup_path
    end
end
