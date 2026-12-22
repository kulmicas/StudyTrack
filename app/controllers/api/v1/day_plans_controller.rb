module Api
  module V1
    # Replace a day's plan (minutes per course and, optionally, the deadline each course's time is for,
    # the selected coursework and the course that matters most) through
    # Ops::ReplanDay, the same command the app and its assistant use.
    class DayPlansController < BaseController
      MAX_DAYS_AHEAD = 14
      DECISIONS = [ nil, "provisional", "agree", "rest" ].freeze

      before_action -> { require_scope!("plan:write") }

      def update
        date = path_date
        cursor = expected_event_id
        request_data = parse_body

        idempotent_write do
          today = study_day.date_at
          unless date.between?(today, today + MAX_DAYS_AHEAD)
            raise Ops::Command::Rejected, "Plan today or a study day up to #{MAX_DAYS_AHEAD} days ahead."
          end

          plan = DayPlan.for_date(date)
          check_expected_event!(cursor, plan)
          result = Ops::ReplanDay.call(actor: integration_actor, study_date: date, operation_id: SecureRandom.uuid,
            expected_revision: plan.revision, entries: entries_for(plan, request_data),
            item_ids: request_data[:item_ids], decision: request_data[:decision], matters_most: request_data[:matters_most])
          [ 200, write_response("plan", result) ]
        end
      end

      private
        def parse_body
          body = request.request_parameters
          decision = body["decision"]
          allocations = body.fetch("allocations", [])
          item_ids = body["item_ids"]
          matters_most = body.fetch("matters_most_course_id", :keep)
          valid = DECISIONS.include?(decision) && allocations.is_a?(Array) && allocations.size <= 50 &&
            allocations.all? { |row| valid_allocation?(row) } &&
            (item_ids.nil? || item_ids.is_a?(Array) && item_ids.size <= 100) &&
            (matters_most.in?([ :keep, nil ]) || matters_most.is_a?(Integer) && matters_most.positive?) &&
            (decision != "rest" || allocations.empty? && item_ids.nil? && matters_most.in?([ :keep, nil ]))
          unless valid
            raise InvalidField, "Send allocations as [{course_id, minutes 0–1440, starting_point?, commitment_id?}], " \
              "optional item_ids and matters_most_course_id, and decision provisional, agree or rest (rest takes no allocations or items)."
          end

          { allocations:, item_ids:, matters_most:, decision: (decision unless decision == "provisional") }
        end

        def valid_allocation?(row)
          row.is_a?(Hash) && (row.keys - %w[course_id minutes starting_point commitment_id]).empty? &&
            row["course_id"].is_a?(Integer) && row["course_id"].positive? &&
            row["minutes"].is_a?(Integer) && row["minutes"].between?(0, 1440) &&
            (row["starting_point"].nil? || row["starting_point"].is_a?(String)) &&
            (row["commitment_id"].nil? || row["commitment_id"].is_a?(Integer))
        end

        # PUT replaces the allocations: a course left out, or sent with 0 minutes, loses its time.
        def entries_for(plan, request_data)
          return [] if request_data[:decision] == "rest"

          given = request_data[:allocations].map do |row|
            entry = { course_id: row["course_id"], minutes: (row["minutes"] if row["minutes"].positive?) }
            entry[:nudge] = row["starting_point"].presence if row.key?("starting_point")
            entry[:commitment_id] = row["commitment_id"] if row.key?("commitment_id")
            entry
          end
          removed = plan.allocations.pluck(:course_id) - given.map { |entry| entry[:course_id] }
          given + removed.map { |course_id| { course_id:, minutes: nil } }
        end
    end
  end
end
