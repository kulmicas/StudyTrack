module Ops
  # Undoes everything one assistant reply changed, newest change first, in one transaction: all of
  # it or none. Later changes to the same records are fine when they came from this reply (or undid
  # part of it); anything else edited since stops the undo, as it does for a single change.
  class UndoAgentTurn < UndoAgentEvent
    def call(turn_id:)
      require_owner!
      transaction do
        turn = AgentTurn.find(turn_id)
        events = Event.by_agent.where(agent_turn_id: turn.id).where.not(entity_type: "CheckIn")
          .includes(:reversal).order(:id).to_a
        @turn_event_ids = events.map(&:id)
        @last_event_before_undo = Event.maximum(:id)
        pending = events.select { |event| undoable_head?(event) && event.reversal.nil? }
        raise Rejected, "Everything from this reply is already undone." if pending.empty?

        pending.reverse_each { |event| reverse(event) unless event.reload.reversal }
        pending.size
      end
    rescue ActiveRecord::RecordInvalid, ActiveRecord::RecordNotUnique,
           ActiveRecord::DeleteRestrictionError, ActiveRecord::InvalidForeignKey
      raise Rejected, "Other study records depend on these changes.", cause: nil
    end

    private
      # Grouped writes (a plan, a syllabus import) are undone through the event that heads them.
      def undoable_head?(event)
        event.operation_id.nil? || event.entity_type == "DayPlan" ||
          (event.entity_type == "Course" && event.op == "apply_course_intake")
      end

      def later_changes(event)
        super.where(id: ..@last_event_before_undo).where.not(id: @turn_event_ids)
          .where.not(id: Event.where(reverts_event_id: @turn_event_ids).select(:id))
      end
  end
end
