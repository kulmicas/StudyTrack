class SetupsController < ApplicationController
  layout "foundation"

  skip_before_action :require_setup
  before_action :ensure_setup_available

  def show
    @owner = User.new(timezone: "Etc/UTC")
  end

  def create
    attributes = params.expect(user: %i[ timezone rollover_hour ai_provider ai_model ai_api_key ])
    @owner = User.new(attributes.except(:ai_api_key))

    Ops::SetupOwner.call(actor: "owner", owner_attributes: attributes.to_h.symbolize_keys, require_assistant: true)
    redirect_to onboarding_path, status: :see_other
  rescue ActiveRecord::RecordInvalid, Ops::Command::Rejected => error
    flash.now.alert = error.message
    render :show, status: :unprocessable_entity
  end

  private
    def ensure_setup_available
      redirect_to root_path if User.exists?
    end
end
