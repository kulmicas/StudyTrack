module Api
  module V1
    # Record or update the owner's evening check-in for today or a past study day, relayed by
    # their agent. Omitted fields keep their saved values.
    class CheckInsController < BaseController
      FIELDS = {
        "rating" => :my_rating, "how_it_went" => :my_words, "obstacles" => :obstacles,
        "tomorrow_load" => :tomorrow_load, "tomorrow_focus" => :tomorrow_focus,
        "notes_for_tomorrow" => :notes_for_tomorrow
      }.freeze

      before_action -> { require_scope!("check_in:write") }

      def update
        date = path_date or return
        cursor = expected_event_id or return
        fields = parse_fields or return
        key = idempotency_key or return

        idempotent_write(key) do
          check_expected_event!(cursor, [ "CheckIn", CheckIn.for_date(date)&.id ])
          check_in = Ops::SaveCheckIn.call(actor: integration_actor, study_date: date, **fields)
          [ 200, write_response("check_in", check_in_data(check_in)) ]
        end
      end

      private
        def parse_fields
          body = request.request_parameters.except("expected_event_id")
          valid = (body.keys - FIELDS.keys).empty? &&
            (body["rating"].nil? || body["rating"].is_a?(Integer)) &&
            (body["obstacles"].nil? || body["obstacles"].is_a?(Array) && body["obstacles"].all?(String)) &&
            %w[how_it_went tomorrow_load tomorrow_focus notes_for_tomorrow].all? { |name| body[name].nil? || body[name].is_a?(String) }
          unless valid
            render_error("invalid_request", "Send only #{FIELDS.keys.join(', ')} and expected_event_id, with the documented types.",
              status: :bad_request)
            return
          end

          body.to_h { |name, value| [ FIELDS.fetch(name), value ] }
        end

        def check_in_data(check_in)
          { "study_date" => check_in.study_date.iso8601, "rating" => check_in.my_rating,
            "rating_word" => check_in.rating_word, "how_it_went" => check_in.my_words,
            "obstacles" => check_in.obstacles, "tomorrow_load" => check_in.tomorrow_load,
            "tomorrow_focus" => check_in.tomorrow_focus, "notes_for_tomorrow" => check_in.notes_for_tomorrow,
            "recorded_by" => check_in.created_by }
        end
    end
  end
end
