module Api
  module V1
    class BaseController < ActionController::API
      include Authentication

      prepend_before_action :authenticate_integration!

      rescue_from ActionDispatch::Http::Parameters::ParseError, ActionController::ParameterMissing,
        with: :invalid_request
      rescue_from Ops::Command::Rejected, ActiveRecord::RecordInvalid, with: :rejected

      private
        def authenticate_integration!
          response.headers["Cache-Control"] = "no-store"
          @bearer_token = request.headers["Authorization"].to_s[/\ABearer ([^\s]+)\z/i, 1]
          @integration_token = IntegrationToken.authenticate(@bearer_token)
          return if @integration_token

          unauthorized
        end

        def unauthorized
          response.headers["WWW-Authenticate"] = "Bearer"
          render_error("unauthorized", "A valid Bearer token is required.", status: :unauthorized)
        end

        def require_scope!(scope)
          return if @integration_token.scope?(scope)

          render_error("insufficient_scope", "This request requires the #{scope} scope.", status: :forbidden)
        end

        def setup_required
          render_error("setup_required", "Complete StudyTrack setup first.", status: :service_unavailable)
        end

        def integration_actor
          "client:#{@integration_token.name}"
        end

        def invalid_request
          render_error("invalid_request", "The request is malformed.", status: :bad_request)
        end

        def rejected(error)
          render_error("rejected", error.message, status: 422)
        end

        def render_error(code, message, status:)
          render json: { error: { code:, message: } }, status:
        end

        def timer_data(session)
          {
            id: session.id,
            course_id: session.course_id,
            started_at: session.started_at.utc.iso8601(6)
          }
        end
    end
  end
end
