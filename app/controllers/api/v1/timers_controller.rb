module Api
  module V1
    class TimersController < BaseController
      before_action -> { require_scope!("timer") }

      def start
        course_id = body_id(:course_id)
        timer_write(201) { Ops::StartTimer.call(actor: integration_actor, course_id:) }
      end

      def stop
        session_id = body_id(:session_id)
        timer_write(200) { Ops::StopTimer.call(actor: integration_actor, session_id:) }
      end

      private
        def body_id(key)
          value = request.request_parameters[key]
          return value if value.is_a?(Integer) && value.between?(1, 2**63 - 1)

          raise InvalidField, "#{key} must be a positive integer in the request body."
        end

        # An Idempotency-Key is optional here (timers predate it), but with one a retry after a
        # timeout replays the first answer instead of failing on a timer that already started or stopped.
        def timer_write(status)
          if request.headers.key?("Idempotency-Key")
            idempotent_write { [ status, timer_json(yield) ] }
          else
            session = yield
            Turbo::StreamsChannel.broadcast_refresh_to(Current.user, :today)
            render json: timer_json(session), status:
          end
        end

        def timer_json(session)
          timer_data(session).merge(ended_at: session.ended_at&.utc&.iso8601(6))
        end
    end
  end
end
