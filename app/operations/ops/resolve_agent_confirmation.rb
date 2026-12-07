module Ops
  class ResolveAgentConfirmation < Command
    def call(owner:, confirmation_id:, approved:)
      require_owner!
      transaction do
        confirmation = AgentConfirmation.joins(agent_turn: :agent_conversation)
          .where(agent_conversations: { user_id: owner.id }).find(confirmation_id)
        raise Rejected, "This request has already been reviewed." unless confirmation.pending?

        apply(confirmation, owner) if approved
        confirmation.update!(status: approved ? :confirmed : :dismissed)
      end
    end

    private
      def apply(confirmation, owner)
        arguments = confirmation.arguments
        unless AgentConfirmation.state_for(confirmation.action, arguments) == confirmation.before
          raise Rejected, "The records changed. Ask the assistant to review them again."
        end

        turn = confirmation.agent_turn
        Current.set(agent_turn: turn) do
          case confirmation.action
          when "archive_course"
            ConfirmedArchive.call(actor: turn.actor, course_id: arguments.fetch("course_id"))
          when "drop_commitment"
            SetCommitmentOutcome.call(actor: turn.actor, commitment_id: arguments.fetch("commitment_id"),
              outcome: "dropped", confirmed: true)
          when "delete_commitment"
            DeleteCommitment.call(actor: turn.actor, commitment_id: arguments.fetch("commitment_id"), confirmed: true)
          when "clear_plan"
            today = StudyDay.new(owner).date_at
            date = Date.iso8601(arguments.fetch("study_date"))
            raise Rejected, "This plan is outside today and tomorrow." unless date.in?([ today, today + 1 ])

            plan = DayPlan.for_date(date)
            if plan.persisted? && Event.where(entity_type: "DayPlan", entity_id: plan.id).where(created_at: confirmation.created_at..).exists?
              raise Rejected, "The plan changed. Ask the assistant to review it again."
            end
            ReplanDay.call(actor: turn.actor, study_date: date, operation_id: "legacy-confirmation-#{confirmation.id}",
              expected_revision: plan.revision, entries: arguments.fetch("entries").map(&:symbolize_keys))
          end
        end
      rescue ActiveRecord::RecordNotFound
        raise Rejected, "The records changed. Ask the assistant to review them again.", cause: nil
      end

      class ConfirmedArchive < Command
        def call(course_id:)
          course = Course.active.find(course_id)
          raise Rejected, "Stop the course timer before archiving." if course.study_sessions.running.exists?

          course.archived_at = Time.current
          save(course)
        end
      end
  end
end
