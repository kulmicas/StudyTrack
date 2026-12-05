module Ops
  class StopTimer < Command
    def call(session_id:)
      require_owner_or_client!
      transaction do
        session = StudySession.running.find_by(id: session_id)
        raise Rejected, "This timer is no longer running." unless session

        session.ended_at = Time.current
        save(session)
      end
    end
  end
end
