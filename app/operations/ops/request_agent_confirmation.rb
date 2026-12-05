module Ops
  class RequestAgentConfirmation < Command
    def call(turn:, action:, **arguments)
      raise Rejected, "Unknown confirmation." unless @actor == turn.actor

      transaction do
        arguments = arguments.as_json
        before = AgentConfirmation.state_for(action, arguments)
        turn.agent_confirmations.find_or_create_by!(action:, arguments:, before:)
      end
    end
  end
end
