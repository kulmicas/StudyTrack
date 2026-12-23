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

      # A JSON body field with the wrong type or format.
      class InvalidField < StandardError; end
      rescue_from InvalidField, with: ->(error) { render_error("invalid_request", error.message, status: :bad_request) }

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

        # Any one of the given scopes is enough.
        def require_scope!(*scopes)
          return if scopes.any? { |scope| @integration_token.scope?(scope) }

          render_error("insufficient_scope", "This request requires the #{scopes.join(' or ')} scope.", status: :forbidden)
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

          raise InvalidField, "expected_event_id must be the event_id from your latest context."
        end

        # Inside the write transaction: reject when any of the given records changed after the
        # client's cursor, or when the cursor is ahead of this server. Records not saved yet (or nil)
        # have no history to conflict with.
        def check_expected_event!(cursor, *records)
          latest = Event.maximum(:id) || 0
          if cursor > latest
            raise StaleContext.new("stale_cursor", "expected_event_id is ahead of this server. Fetch fresh context.")
          end

          saved = records.compact.select(&:persisted?)
          changed = saved.group_by { |record| record.class.name }.any? do |type, group|
            Event.where(entity_type: type, entity_id: group.map(&:id)).where(id: (cursor + 1)..).exists?
          end
          raise StaleContext.new("conflict", "This changed since your context was generated. Fetch fresh context and decide again.") if changed
        end

        def idempotency_key
          key = request.headers["Idempotency-Key"].to_s
          return key if key.match?(ApiIdempotencyKey::FORMAT)

          raise InvalidField, "Send a unique Idempotency-Key header of 8–128 letters, digits, '_', '-', '.' or ':'."
        end

        # Runs the block (which returns [status, body]) and stores its response under the client's
        # Idempotency-Key in the same transaction. A retry with the same key and request replays the
        # stored response without writing again.
        def idempotent_write
          key = idempotency_key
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
          raise InvalidField, "Use an ISO 8601 study date (YYYY-MM-DD)."
        end

        def path_id
          Integer(request.path_parameters[:id].to_s, 10)
        rescue ArgumentError
          raise ActiveRecord::RecordNotFound
        end

        # The JSON body fields named in spec ({ name: type }), type-checked. Absent fields are left
        # out, so a PATCH changes only what it sends. Types: :string, :text (string or null),
        # :date, :nullable_date, :integer, :nullable_integer, :boolean, :array.
        def body_fields(spec)
          body = request.request_parameters
          spec.each_with_object({}) do |(name, type), fields|
            next unless body.key?(name.to_s)

            fields[name] = cast_field(name, type, body[name.to_s])
          end
        end

        def require_fields!(fields, *names)
          missing = names.reject { |name| fields[name].present? }
          raise InvalidField, "Missing #{missing.join(', ')}." if missing.any?
        end

        def cast_field(name, type, value)
          return nil if value.nil? && type.in?(%i[text nullable_date nullable_integer])

          case type
          when :string, :text then return value if value.is_a?(String)
          when :date, :nullable_date
            return Date.iso8601(value) if value.is_a?(String) && value.match?(/\A\d{4}-\d{2}-\d{2}\z/)
          when :integer, :nullable_integer then return value if value.is_a?(Integer)
          when :boolean then return value if value == true || value == false
          when :array then return value if value.is_a?(Array)
          end
          raise InvalidField, "#{name} must be #{FIELD_TYPES.fetch(type)}."
        rescue Date::Error
          raise InvalidField, "#{name} must be #{FIELD_TYPES.fetch(type)}."
        end

        FIELD_TYPES = {
          string: "a string", text: "a string or null", date: "an ISO date (YYYY-MM-DD)",
          nullable_date: "an ISO date (YYYY-MM-DD) or null", integer: "an integer",
          nullable_integer: "an integer or null", boolean: "true or false", array: "an array"
        }.freeze

        def course_data(course)
          { "id" => course.id, "name" => course.name, "color" => course.color, "brief_md" => course.brief_md,
            "weekly_minutes" => course.weekly_minutes,
            "archived" => course.archived_at.present? }
        end

        def commitment_data(commitment)
          { "id" => commitment.id, "course_id" => commitment.course_id, "title" => commitment.title,
            "kind" => commitment.kind, "due_on" => commitment.due_on&.iso8601, "due_time" => commitment.due_time,
            "due_timezone" => commitment.due_timezone, "note" => commitment.note, "outcome" => commitment.outcome,
            "resolved_at" => commitment.resolved_at&.utc&.iso8601 }
        end

        def list_data(list, items: list.items.where(archived_at: nil).order(:position, :id).limit(500))
          { "id" => list.id, "course_id" => list.course_id, "name" => list.name, "done_means" => list.done_means,
            "target_on" => list.target_on&.iso8601, "display" => list.display, "archived" => list.archived_at.present?,
            "items" => items.map { |item| item_data(item) } }
        end

        def item_data(item)
          { "id" => item.id, "list_id" => item.list_id, "label" => item.label, "title" => item.title,
            "group_label" => item.group_label, "due_on" => item.due_on&.iso8601, "note" => item.note,
            "commitment_id" => item.commitment_id, "done" => item.done?,
            "done_on" => item.completion_date(study_day)&.iso8601, "archived" => item.archived_at.present? }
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
