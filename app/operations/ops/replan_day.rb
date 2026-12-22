module Ops
  class ReplanDay < Command
    class Conflict < Rejected; end

    # entries patch courses: { course_id:, minutes:, nudge:, commitment_id: }, where minutes nil removes
    # the course. item_ids replaces the chosen work. matters_most names the one course the day is
    # judged by, or nil for none. Left out, it keeps the current one, or follows the owner's evening
    # answer when that is newer than the plan.
    def call(study_date:, operation_id:, expected_revision:, entries:, item_ids: nil, decision: nil, matters_most: :keep)
      validate_request!(operation_id, expected_revision, decision)
      @operation_id = operation_id
      request = [ study_date, expected_revision, entries, item_ids, decision, *([ matters_most ] unless matters_most == :keep) ].as_json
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
          matters_most = nil
        end
        rows = assign_allocations(plan, entries)
        chosen = plan.item_ids
        if item_ids
          apply_items(plan, item_ids)
          plan.item_ids = plan.items.ids
        end
        focus = plan.check_in_focus if matters_most == :keep
        focus = nil unless focus && rows[focus.focus_course_id]&.minutes.to_i.positive?
        rows[focus.focus_course_id].commitment ||= focus.tomorrow_focus_commitment if focus
        judge_by_time(rows, dropped: chosen - plan.item_ids)
        rows.each_value { |row| save(row) }
        apply_priority(plan, matters_most, focus)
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

      # The day's allocations by course with the entries applied, not yet saved: each row is saved once
      # per edit, so Undo can reverse it. Removed courses are deleted here.
      def assign_allocations(plan, entries)
        ids = entries.map { |entry| entry.fetch(:course_id) }
        allowed = Course.active.or(Course.where(id: plan.allocations.select(:course_id)))
        unless ids.uniq == ids && allowed.where(id: ids).count == ids.size
          raise Rejected, "Choose distinct courses from this plan or your active courses."
        end

        rows = plan.allocations.index_by(&:course_id)
        entries.each do |entry|
          course_id, minutes = entry.values_at(:course_id, :minutes)
          if entry.fetch(:minutes).nil?
            row = rows.delete(course_id)
            delete(row) if row
            next
          end

          row = rows[course_id] ||= Allocation.new(study_date: plan.study_date, course_id:)
          row.minutes = minutes
          row.nudge = entry[:nudge] if entry.key?(:nudge)
          row.commitment_id = entry[:commitment_id] if entry.key?(:commitment_id)
          if row.will_save_change_to_nudge? && row.nudge.to_s.length > 240
            raise Rejected, "Use a starting point of up to 240 characters."
          end
        end
        rows
      end

      # Chosen work decides whether a course is done, unless this edit changes the course after all of
      # its remaining work is done. The time it gets now is then for something else.
      def judge_by_time(rows, dropped:)
        work = Item.planned_on(rows.values.first.study_date).includes(:commitment, :list).group_by { |item| item.list.course_id } if rows.any?
        dropped_from = Item.where(id: dropped).joins(:list).pluck("lists.course_id")
        rows.each do |course_id, row|
          items = work.fetch(course_id, [])
          if items.empty? || !items.all?(&:done?)
            row.work_decides = true
          elsif row.will_save_change_to_minutes? || dropped_from.include?(course_id)
            row.work_decides = false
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

        if agent? && items.any? { |item| !item.sourced? }
          raise Rejected, "The assistant can only select sourced items."
        end

        selected.reject { |item| ids.include?(item.id) }.each { |item| schedule(item, nil) }
        items.each { |item| schedule(item, plan.study_date) }
      end

      def apply_priority(plan, course_id, focus)
        on_plan = plan.target_course_ids
        if course_id == :keep
          course_id = focus ? focus.focus_course_id : plan.priority_course_id
        elsif course_id && !on_plan.include?(course_id)
          raise Rejected, "Give the course that matters most some time or work in this plan."
        end
        plan.priority_course_id = (course_id if on_plan.include?(course_id))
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
