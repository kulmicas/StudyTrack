module Api
  module V1
    class EventsController < BaseController
      include ActionController::Live

      MAX_REPLAY = 100
      STREAM_DURATION = 25
      POLL_INTERVAL = 1
      # Each stream holds a Puma thread (five by default) for up to STREAM_DURATION. Two streams, one
      # per token, so a widget and a personal agent can both listen and three threads stay free.
      MAX_STREAMS = 2
      STREAMS = Set.new
      STREAMS_LOCK = Mutex.new

      before_action -> { require_scope!("read") }

      def show
        cursor = parse_cursor
        return if performed?
        if (busy = claim_stream)
          response.headers["Retry-After"] = "2"
          return render_error("stream_busy", busy, status: :service_unavailable)
        end

        begin
          stream_events(cursor)
        rescue ActionController::Live::ClientDisconnected, IOError
          # A client may close the connection at any time.
        ensure
          response.stream.close if response.committed?
          STREAMS_LOCK.synchronize { STREAMS.delete(@integration_token.id) }
        end
      end

      private
        # Reserves this token's stream. Returns why it can't, or nil once reserved.
        def claim_stream
          STREAMS_LOCK.synchronize do
            if STREAMS.include?(@integration_token.id)
              "This token already has an open event stream. Reconnect after it closes."
            elsif STREAMS.size >= MAX_STREAMS
              "The event stream is busy."
            else
              STREAMS.add(@integration_token.id)
              nil
            end
          end
        end

        def parse_cursor
          value = request.headers["Last-Event-ID"]
          return if value.nil? || value.empty?
          return value.to_i if value.match?(/\A[0-9]{1,19}\z/) && value.to_i <= 2**63 - 1

          render_error("invalid_request", "Last-Event-ID must be a nonnegative integer.", status: :bad_request)
          nil
        end

        def stream_events(cursor)
          batch = read_batch(cursor)
          return unauthorized unless batch

          response.headers["Content-Type"] = "text/event-stream"
          response.headers["Cache-Control"] = "no-store, no-transform"
          response.headers["Last-Modified"] = Time.current.httpdate
          response.headers["X-Accel-Buffering"] = "no"
          sse = ActionController::Live::SSE.new(response.stream)
          deadline = monotonic_time + STREAM_DURATION
          response.stream.write(": connected\nretry: 2000\n\n")
          last_output = monotonic_time

          while batch
            latest, events = batch
            cursor ||= latest
            if cursor > latest || events.size > MAX_REPLAY
              sse.write({ event_id: latest }, event: "reset", id: latest)
              cursor = latest
              last_output = monotonic_time
            else
              events.each do |event|
                sse.write(event_data(event), event: "change", id: event.id)
                cursor = event.id
                last_output = monotonic_time
              end
            end

            break if monotonic_time >= deadline

            if monotonic_time - last_output >= 10
              response.stream.write(": keepalive\n\n")
              last_output = monotonic_time
            end
            sleep POLL_INTERVAL
            batch = read_batch(cursor)
          end
        end

        def read_batch(cursor)
          ApplicationRecord.with_connection do
            ApplicationRecord.uncached do
              token = IntegrationToken.authenticate(@bearer_token)
              next unless token&.scope?("read")

              latest = Event.maximum(:id) || 0
              events = if cursor
                Event.where(id: (cursor + 1)..latest).order(:id).limit(MAX_REPLAY + 1)
                  .select(:id, :op, :entity_type, :entity_id, :created_at).to_a
              else
                []
              end
              [ latest, events ]
            end
          end
        end

        def event_data(event)
          { id: event.id, op: event.op, entity_type: event.entity_type, entity_id: event.entity_id,
            created_at: event.created_at.utc.iso8601(6) }
        end

        def monotonic_time
          Process.clock_gettime(Process::CLOCK_MONOTONIC)
        end
    end
  end
end
