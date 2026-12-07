module Api
  module V1
    class BaseController < ActionController::API
      include Authentication

      prepend_before_action :authenticate_integration!
      # Request bodies are read as sent. Wrapping would add a copy under the controller's name.
      wrap_parameters false

      rescue_from ActionDispatch::Http::Parameters::ParseError, ActionController::ParameterMissing,
        with: :invalid_request
      rescue_from Ops::Command::Rejected, ActiveRecord::RecordInvalid, with: :rejected
      rescue_from ActiveRecord::RecordNotFound, with: :not_found

      # The write changed state the client had not seen, or the client's cursor is from another
      # database (ahead of this server, as after a restore). Either way: refresh context first.
      class StaleContext < StandardError
        attr_reader :code

        def initialize(code, message)
          @code = code
          super(message)
        end
      end
      rescue_from StaleContext, with: :stale_context

      class IdempotencyMismatch < StandardError; end
      rescue_from IdempotencyMismatch, with: :idempotency_mismatch

      private
        def authenticate_integration!
          response.headers["Cache-Control"] = "no-store"
          @bearer_token = request.headers["Authorization"].to_s[/\ABearer ([^\s]+)\z/i, 1]
          @integration_token = IntegrationToken.authenticate(@bearer_token)
          return @integration_token.touch_last_used! if @integration_token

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

        def render_error(code, message, status:, **details)
          render json: { error: { code:, message:, **details } }, status:
        end

        def not_found
          render_error("not_found", "That record doesn't exist.", status: :not_found)
        end

        def stale_context(error)
          render_error(error.code, error.message, status: :conflict, current_event_id: Event.maximum(:id) || 0)
        end

        def idempotency_mismatch
          render_error("idempotency_key_reused", "This Idempotency-Key was already used for a different request.",
            status: :unprocessable_entity)
        end

        # -- Integration writes ----------------------------------------------------------------

        # The event_id from the context the client based its decision on. Required for every write
        # that can overwrite state, so a client never silently undoes a change it hasn't seen.
        def expected_event_id
          value = request.request_parameters["expected_event_id"]
          return value if value.is_a?(Integer) && value.between?(0, 2**63 - 1)

          render_error("invalid_request", "expected_event_id must be the event_id from your latest context.",
            status: :bad_request)
          nil
        end

        # Inside the write transaction: reject when any of the given records changed after the
        # client's cursor, or when the cursor is ahead of this server.
        def check_expected_event!(cursor, *entities)
          latest = Event.maximum(:id) || 0
          if cursor > latest
            raise StaleContext.new("stale_cursor", "expected_event_id is ahead of this server. Fetch fresh context.")
          end

          changed = entities.any? do |type, id|
            id && Event.where(entity_type: type, entity_id: id).where(id: (cursor + 1)..).exists?
          end
          raise StaleContext.new("conflict", "This changed since your context was generated. Fetch fresh context and decide again.") if changed
        end

        def idempotency_key
          key = request.headers["Idempotency-Key"].to_s
          return key if key.match?(ApiIdempotencyKey::FORMAT)

          render_error("invalid_request", "Send a unique Idempotency-Key header of 8–128 letters, digits, '_', '-', '.' or ':'.",
            status: :bad_request)
          nil
        end

        # Runs the block (which returns [status, body]) and stores its response under the client's
        # Idempotency-Key in the same transaction. A retry with the same key and request replays the
        # stored response without writing again.
        def idempotent_write(key)
          digest = Digest::SHA256.hexdigest([ request.request_method, request.path, request.request_parameters ].to_json)
          replayed = false
          status, body = ApplicationRecord.transaction do
            ApiIdempotencyKey.expired.delete_all
            if (stored = ApiIdempotencyKey.find_by(actor: integration_actor, key:))
              raise IdempotencyMismatch unless stored.request_digest == digest

              replayed = true
              next [ stored.status, stored.body ]
            end

            status, body = yield
            body = body.as_json
            ApiIdempotencyKey.create!(actor: integration_actor, key:, request_digest: digest, status:, body:,
              created_at: Time.current)
            [ status, body ]
          end
          response.headers["Idempotent-Replayed"] = "true" if replayed
          Turbo::StreamsChannel.broadcast_refresh_to(Current.user, :today) unless replayed
          render json: body, status:
        end

        def write_response(key, data)
          { key => data }.merge(AgentContext.new(Current.user.reload, days: 1).today_slice)
        end

        def study_day
          @study_day ||= StudyDay.new(Current.user)
        end

        def path_date
          Date.iso8601(request.path_parameters[:study_date].to_s)
        rescue Date::Error
          render_error("invalid_request", "Use an ISO 8601 study date (YYYY-MM-DD).", status: :bad_request)
          nil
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
