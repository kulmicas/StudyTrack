module Api
  module V1
    # Replace a day's plan (minutes per course and, optionally, the selected coursework) through
    # Ops::ReplanDay, the same command the app and its assistant use.
    class DayPlansController < BaseController
      MAX_DAYS_AHEAD = 14
      DECISIONS = [ nil, "provisional", "agree", "rest" ].freeze

      before_action -> { require_scope!("plan:write") }

      def update
        date = path_date or return
        cursor = expected_event_id or return
        request_data = parse_body or return
        key = idempotency_key or return

        idempotent_write(key) do
          today = study_day.date_at
          unless date.between?(today, today + MAX_DAYS_AHEAD)
            raise Ops::Command::Rejected, "Plan today or a study day up to #{MAX_DAYS_AHEAD} days ahead."
          end

          plan = DayPlan.for_date(date)
          check_expected_event!(cursor, [ "DayPlan", plan.id ])
          result = Ops::ReplanDay.call(actor: integration_actor, study_date: date, operation_id: SecureRandom.uuid,
            expected_revision: plan.revision, entries: entries_for(plan, request_data),
            item_ids: request_data[:item_ids], decision: request_data[:decision])
          [ 200, write_response("plan", result) ]
        end
      end

      private
        def parse_body
          body = request.request_parameters
          decision = body["decision"]
          allocations = body.fetch("allocations", [])
          item_ids = body["item_ids"]
          valid = DECISIONS.include?(decision) && allocations.is_a?(Array) && allocations.size <= 50 &&
            allocations.all? { |row| valid_allocation?(row) } &&
            (item_ids.nil? || item_ids.is_a?(Array) && item_ids.size <= 100) &&
            (decision != "rest" || allocations.empty? && item_ids.nil?)
          unless valid
            render_error("invalid_request", "Send allocations as [{course_id, minutes 0–1440, starting_point?}], " \
              "optional item_ids, and decision provisional, agree or rest (rest takes no allocations or items).",
              status: :bad_request)
            return
          end

          { allocations:, item_ids:, decision: (decision unless decision == "provisional") }
        end

        def valid_allocation?(row)
          row.is_a?(Hash) && (row.keys - %w[course_id minutes starting_point]).empty? &&
            row["course_id"].is_a?(Integer) && row["course_id"].positive? &&
            row["minutes"].is_a?(Integer) && row["minutes"].between?(0, 1440) &&
            (row["starting_point"].nil? || row["starting_point"].is_a?(String))
        end

        # PUT replaces the allocations: a course left out, or sent with 0 minutes, loses its time.
        def entries_for(plan, request_data)
          return [] if request_data[:decision] == "rest"

          given = request_data[:allocations].map do |row|
            entry = { course_id: row["course_id"], minutes: (row["minutes"] if row["minutes"].positive?) }
            entry[:nudge] = row["starting_point"].presence if row.key?("starting_point")
            entry
          end
          removed = plan.allocations.pluck(:course_id) - given.map { |entry| entry[:course_id] }
          given + removed.map { |course_id| { course_id:, minutes: nil } }
        end
    end
  end
end
