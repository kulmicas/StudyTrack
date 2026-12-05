class AgentTurnJob < ApplicationJob
  queue_as :agent

  # Solid Queue and the conversation use the same database.
  self.enqueue_after_transaction_commit = false

  def perform(turn_id)
    turn = AgentTurn.find_by(id: turn_id)
    Agent::Runner.new(turn).call if turn
  end
end
