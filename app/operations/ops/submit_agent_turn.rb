module Ops
  class SubmitAgentTurn < Command
    def call(owner:, message:, view_context:, conversation: nil, kind: nil, title: nil, context_key: nil, new_conversation: false)
      require_owner!
      clean_message = message.to_s.gsub("\r\n", "\n").strip
      context = view_context.stringify_keys
      transaction do
        owner.reload
        thread = resolve_conversation(owner, clean_message, context,
          conversation:, kind:, title:, context_key:, new_conversation:)
        active = thread.agent_turns.active.first
        if active
          raise Rejected, "Wait for the current reply to finish." unless active.expired?

          active.update!(status: :failed, failure: "The reply was interrupted.")
        end

        turn = thread.agent_turns.create!(message: clean_message, view_context: context,
          provider: owner.ai_provider, model: owner.model_for_agent_turn(context))
        thread.update!(title: thread.title.presence || derived_title(clean_message, context), updated_at: Time.current)
        raise Rejected, "The reply could not be queued. Try again." unless AgentTurnJob.perform_later(turn.id)

        turn
      end
    rescue SolidQueue::Job::EnqueueError
      raise Rejected, "The reply could not be queued. Try again.", cause: nil
    end

    private
      def resolve_conversation(owner, message, context, conversation:, kind:, title:, context_key:, new_conversation:)
        return conversation if conversation && conversation.user_id == owner.id

        inferred_kind, inferred_key, inferred_title, force_new = infer_thread(context)
        thread_kind = kind || inferred_kind
        thread_key = context_key || inferred_key
        thread_title = title.presence || inferred_title

        if thread_key.present?
          owner.agent_conversations.find_or_create_by!(context_key: thread_key) do |record|
            record.kind = thread_kind
            record.title = thread_title
          end
        elsif new_conversation || force_new
          owner.agent_conversations.create!(kind: thread_kind, title: thread_title || derived_title(message, context))
        else
          owner.agent_conversations.where(kind: thread_kind).recent.first ||
            owner.agent_conversations.create!(kind: thread_kind, title: thread_title || derived_title(message, context))
        end
      end

      def infer_thread(context)
        if context["mode"] == "onboarding"
          [ "onboarding", "onboarding", "Course setup", false ]
        elsif (date_str = context["check_in_date"]).present?
          label = format_date_label(date_str)
          [ "check_in", "check_in:#{date_str}", label ? "Check-in · #{label}" : "Check-in", false ]
        elsif context["mode"] == "replan"
          label = format_date_label(context["replan_date"])
          [ "replan", nil, label ? "Re-plan · #{label}" : "Re-plan today", true ]
        elsif context["view"] == "course" && context["entity_id"].present?
          course = Course.find_by(id: context["entity_id"])
          [ "course", "course:#{context["entity_id"]}", course&.name || "Course chat", false ]
        else
          [ "chat", nil, nil, false ]
        end
      end

      def format_date_label(value)
        Date.iso8601(value.to_s).strftime("%a %-d %b")
      rescue Date::Error
        nil
      end

      def derived_title(message, context)
        if (date_str = context["plan_date"]).present? && (label = format_date_label(date_str))
          return "Plan · #{label}"
        end

        message.lines.first.to_s.strip.truncate(60).presence || "Conversation"
      end
  end
end
