module Ops
  class UndoAgentEvent < Command
    ENTITIES = [ Allocation, Course, StudySession, List, Item, ProgressMark, Commitment, CommitmentEvidence, CheckIn, StudyPreference ].index_by(&:name).freeze

    def call(event_id:)
      require_owner!
      transaction do
        reverse(Event.by_agent.or(Event.course_intakes.where(actor: "owner")).find(event_id))
      end
    rescue ActiveRecord::RecordInvalid, ActiveRecord::RecordNotUnique,
           ActiveRecord::DeleteRestrictionError, ActiveRecord::InvalidForeignKey
      raise Rejected, "Other study records depend on this change.", cause: nil
    end
    private
      def reverse(event)
        return reverse_plan(event) if event.entity_type == "DayPlan"
        return reverse_intake(event) if event.entity_type == "Course" && event.op == "apply_course_intake"
        raise Rejected, "Undo this edit from its grouped change." if event.operation_id

        reverse_record(event)
      end

      def reverse_plan(event)
        plan = DayPlan.find(event.entity_id)
        ensure_current!(event, plan)
        Event.where(operation_id: event.operation_id).where.not(id: event.id).order(id: :desc).each do |change|
          reverse_record(change)
        end
        before = event.before || {}
        plan.rest = before.fetch("rest", false)
        plan.priority_course_id = before["priority_course_id"]
        plan.item_ids = before.fetch("item_ids") { plan.items.ids }
        plan.revision += 1
        @operation_data = { result: plan.selection }
        save(plan, reverts_event: event)
      end

      def reverse_intake(event)
        raise Rejected, "This change was already undone." if event.reversal

        Event.where(operation_id: event.operation_id).where.not(id: event.id).order(id: :desc).each do |change|
          reverse_record(change)
        end
        Event.create!(
          actor: @actor, op: "undo_agent_event",
          entity_type: event.entity_type, entity_id: event.entity_id,
          before: event.after, after: nil,
          agent_turn: Current.agent_turn, reverts_event: event
        )
      end

      def ensure_current!(event, record)
        raise Rejected, "This change was already undone." if event.reversal

        if later_changes(event).exists?
          raise Rejected, "This record has changed since the assistant edited it."
        end

        expected = legacy_state(event, event.after)
        current = serialize(record, snapshot(record)).as_json.slice(*expected.keys) if record && expected
        unless record.nil? && expected.nil? || current && current == expected
          raise Rejected, "This record has changed since the assistant edited it."
        end
      end

      def later_changes(event)
        Event.where(entity_type: event.entity_type, entity_id: event.entity_id).where(id: (event.id + 1)..)
      end

      def reverse_record(event)
        entity = ENTITIES[event.entity_type]
        raise Rejected, "This change cannot be undone." unless entity
        record = entity.find_by(id: event.entity_id)
        ensure_current!(event, record)

        if event.before
          record ||= entity.new
          record.assign_attributes(legacy_state(event, event.before))
          record.study_date = StudyDay.new(User.sole).date_at if record.is_a?(Item) && record.done_on
          save(record, reverts_event: event)
        else
          if (record.is_a?(Item) && record.progress_marks.exists?) ||
              (record.is_a?(Commitment) && record.items.exists?)
            raise Rejected, "Other study records depend on this change."
          end

          undo_implicit_list(record, event) if record.is_a?(Course)
          delete(record, reverts_event: event)
        end
      end

      def legacy_state(event, data)
        return data unless data && event.entity_type == "CheckIn" && !data.key?("notes_for_tomorrow")

        data.merge("my_rating" => data["my_rating"] && (data["my_rating"] + 1) / 2,
          "tomorrow_load" => { "regular" => "medium", "long" => "hard" }.fetch(data["tomorrow_load"], data["tomorrow_load"]))
      end

      def undo_implicit_list(course, course_event)
        list = course.lists.find_by(name: "Loose", position: 0)
        return unless list

        implicit_event = Event.by_agent.where(op: "upsert_course", actor: course_event.actor,
          agent_turn_id: course_event.agent_turn_id, entity_type: "List", entity_id: list.id, before: nil)
          .where(id: (course_event.id + 1)..).first
        reverse_record(implicit_event) if implicit_event && !implicit_event.reversal
      end
  end
end
