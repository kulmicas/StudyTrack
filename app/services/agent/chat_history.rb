module Agent
  class ChatHistory
    PAGE_SIZE = 20
    CONVERSATION_LIST_LIMIT = 15

    attr_reader :owner, :before_turn_id, :conversation

    def initialize(owner, conversation: nil, before_turn_id: nil, fresh: false)
      @owner = owner
      @before_turn_id = before_turn_id
      @fresh = fresh
      @conversation = fresh ? nil : (conversation || default_conversation)
    end

    def fresh? = @fresh

    def turns
      return [] unless conversation

      scope = conversation.agent_turns
      scope = scope.where(id: ...before_turn_id) if before_turn_id
      scope.order(id: :desc).limit(PAGE_SIZE + 1).to_a
    end

    def conversations
      @conversations ||= owner.agent_conversations.joins(:agent_turns).distinct.recent.limit(CONVERSATION_LIST_LIMIT).to_a
    end

    def history_id
      before_turn_id ? "agent_older_history" : "agent_history"
    end

    def self.broadcast_turn(turn)
      Turbo::StreamsChannel.broadcast_replace_to(turn.user, :chat, target: ActionView::RecordIdentifier.dom_id(turn),
        partial: "chat/turn", locals: { turn: })
    end

    private
      def default_conversation
        owner.agent_conversations.where(kind: %w[chat replan course]).joins(:agent_turns).distinct.recent.first ||
          owner.agent_conversations.joins(:agent_turns).distinct.recent.first
      end
  end
end
