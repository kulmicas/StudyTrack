class AiModelsController < ApplicationController
  skip_before_action :require_setup, if: -> { !User.exists? }

  def create
    provider = params[:provider].to_s
    unless Agent::Provider.known_provider?(provider)
      return render json: { provider:, source: "catalog", models: [] }, status: :ok
    end

    submitted_key = params[:api_key].to_s.strip.presence
    key = submitted_key || (Current.user.ai_api_key if Current.user&.ai_provider == provider)
    result = Agent::ModelCatalog.for_provider(
      provider,
      api_key: key,
      refresh: params[:refresh] == "1",
      live: params[:live] != "0"
    )
    render json: { provider:, source: result[:source], models: result[:models].map(&:as_json) }, status: :ok
  end
end
