module Ops
  class ReplanDay < Command
    class Conflict < Rejected; end

    def call(study_date:, operation_id:, expected_revision:, entries:, item_ids: nil, decision: nil)
      validate_request!(operation_id, expected_revision, decision)
      @operation_id = operation_id
      request = [ study_date, expected_revision, entries, item_ids, decision ].as_json
      transaction do
        prior = Event.find_by(operation_id:, entity_type: "DayPlan")
        return replay(prior, request) if prior
        raise Rejected, "This operation ID was already used for a different edit." if Event.where(operation_id:).exists?

        plan = DayPlan.for_date(study_date)
        raise Conflict, "The plan changed in another session. Reload it and try again." unless plan.revision == expected_revision

        before = plan.selection
        if decision == "rest"
          raise Rejected, "Mark rest without supplying time or selected items." if entries.any? || item_ids.present?

          entries = plan.allocations.map { |row| { course_id: row.course_id, minutes: nil } }
          item_ids = []
        end
        apply_allocations(plan, entries)
        apply_items(plan, item_ids) if item_ids
        after = plan.selection
        plan.rest = decision == "rest" if decision || after != before
        if decision == "agree" && after["allocations"].empty? && after["item_ids"].empty?
          raise Rejected, "Add time or select work before agreeing to a plan."
        end

        plan.baseline ||= after if decision == "agree"
        plan.revision += 1
        result = describe(plan, before, after)
        @operation_data = { request:, result: }
        save(plan)
        result
      end
    end

    private
      def describe(plan, before, after)
        detail = remaining(plan.study_date, before, after)
        after.merge("study_date" => plan.study_date.iso8601, "revision" => plan.revision, "state" => plan.state,
          "baseline" => plan.baseline, "remaining" => detail,
          "items_added" => after.fetch("item_ids") - before.fetch("item_ids"),
          "items_removed" => before.fetch("item_ids") - after.fetch("item_ids"),
          "remaining_total" => { "before" => detail.sum { |row| row["before"] }, "after" => detail.sum { |row| row["after"] } })
      end

      def validate_request!(id, revision, decision)
        unless id.is_a?(String) && id.match?(/\A[\w-]{1,100}\z/) && revision.is_a?(Integer) && revision >= 0 &&
            decision.in?([ nil, "agree", "rest", "provisional" ])
          raise Rejected, "A valid operation ID, revision, and plan decision are required."
        end
      end

      def replay(event, request)
        unless event.actor == @actor && event.operation_data.fetch("request") == request
          raise Rejected, "This operation ID was already used for a different edit."
        end

        event.operation_data.fetch("result")
      end

      def apply_allocations(plan, entries)
        ids = entries.map { |entry| entry.fetch(:course_id) }
        allowed = Course.active.or(Course.where(id: plan.allocations.select(:course_id)))
        unless ids.uniq == ids && allowed.where(id: ids).count == ids.size
          raise Rejected, "Choose distinct courses from this plan or your active courses."
        end

        entries.each do |entry|
          row = plan.allocations.find_or_initialize_by(course_id: entry.fetch(:course_id))
          minutes = entry.fetch(:minutes)
          if minutes.nil?
            delete(row) if row.persisted?
          else
            row.minutes = minutes
            row.nudge = entry[:nudge] if entry.key?(:nudge)
            if row.will_save_change_to_nudge? && row.nudge.to_s.length > 240
              raise Rejected, "Use a starting point of up to 240 characters."
            end
            save(row)
          end
        end
      end

      def apply_items(plan, ids)
        unless ids.is_a?(Array) && ids.uniq == ids && ids.all? { |id| id.is_a?(Integer) && id.positive? }
          raise Rejected, "Choose distinct existing item IDs."
        end

        selected = plan.items.to_a
        additions = ids - selected.map(&:id)
        items = Item.open.where(id: additions).joins(list: :course).merge(List.active).merge(Course.active).to_a
        today = StudyDay.new(User.sole).date_at
        # Unfinished work moves forward (today's item into tomorrow's plan, as at check-in), but an
        # item already planned for this day or a later one stays where it is.
        held = items.select { |item| item.planned_on && item.planned_on >= today && item.planned_on >= plan.study_date }
        unless items.size == additions.size && held.empty?
          raise Rejected, "Choose open items. An item already planned for a later day must be cleared from that plan first."
        end

        if @actor.start_with?("agent:") && items.any? { |item| !item.sourced? }
          raise Rejected, "The assistant can only select sourced items."
        end

        selected.reject { |item| ids.include?(item.id) }.each { |item| schedule(item, nil) }
        items.each { |item| schedule(item, plan.study_date) }
      end

      def schedule(item, date)
        item.planned_on = date
        item.study_date = StudyDay.new(User.sole).date_at if item.done_on?
        save(item)
      end

      def remaining(date, before, after)
        day = StudyDay.new(User.sole)
        activity = DayActivity.new(study_day: day, date:)
        previous = before.fetch("allocations").index_by { |row| row["course_id"] }
        current = after.fetch("allocations").index_by { |row| row["course_id"] }
        ids = previous.keys | current.keys | activity.sessions.map(&:course_id)
        Course.where(id: ids).order(:id).map do |course|
          clocked = activity.minutes_for(course)
          old_target = previous.dig(course.id, "minutes")
          new_target = current.dig(course.id, "minutes")
          old_remaining = [ old_target.to_i - clocked, 0 ].max
          new_remaining = [ new_target.to_i - clocked, 0 ].max
          { "course_id" => course.id, "course" => course.name, "recorded" => clocked,
            "before" => old_remaining, "after" => new_remaining, "change" => new_remaining - old_remaining,
            "target_changed" => old_target != new_target }
        end
      end
  end
end
