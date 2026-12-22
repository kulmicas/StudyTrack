module Ops
  class EditSession < SaveSession
    def call(session_id:, course_id:, started_at:, ended_at:, note:)
      require_owner!
      transaction do
        session = StudySession.find(session_id)
        raise Rejected, "Stop the timer before editing this session." if session.running?

        save_session(session, course_id:, started_at:, ended_at:, note:)
      end
    end
  end
end
