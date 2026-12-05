module Ops
  class UpdateAgentTurn < Command
    def call(turn:, status:, reply: nil, failure: nil)
      transaction do
        turn.reload
        if status == :running && reply.nil?
          next false unless turn.queued?

          if turn.expired?
            turn.update!(status: :failed, failure: "The reply expired in the queue.")
            next false
          end
          turn.update!(status: :running, started_at: Time.current)
        else
          next false unless turn.running? && !turn.expired?

          turn.update!({ status:, reply:, failure: }.compact)
        end
        true
      end
    end
  end
end
