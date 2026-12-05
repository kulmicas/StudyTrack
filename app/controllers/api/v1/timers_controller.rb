module Api
  module V1
    class TimersController < BaseController
      before_action -> { require_scope!("timer") }

      def start
        course_id = body_id(:course_id)
        return unless course_id

        session = Ops::StartTimer.call(actor: integration_actor, course_id:)
        render_timer(session, status: :created)
      end

      def stop
        session_id = body_id(:session_id)
        return unless session_id

        session = Ops::StopTimer.call(actor: integration_actor, session_id:)
        render_timer(session, status: :ok)
      end

      private
        def body_id(key)
          value = request.request_parameters[key]
          return value if value.is_a?(Integer) && value.between?(1, 2**63 - 1)

          render_error("invalid_request", "#{key} must be a positive integer in the request body.", status: :bad_request)
          nil
        end

        def render_timer(session, status:)
          Turbo::StreamsChannel.broadcast_refresh_to(Current.user, :today)
          render json: timer_data(session).merge(ended_at: session.ended_at&.utc&.iso8601(6)), status:
        end
    end
  end
end
