module Ops
  class DeleteSession < Command
    def call(session_id:)
      require_owner!
      transaction do
        session = StudySession.find(session_id)
        raise Rejected, "Stop the timer before deleting this session." if session.running?

        delete(session)
      end
    end
  end
end
