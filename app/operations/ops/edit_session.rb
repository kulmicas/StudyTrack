module Ops
  class EditSession < Command
    def call(session_id:, course_id:, started_at:, ended_at:, note:)
      require_owner!
      transaction do
        session = StudySession.find(session_id)
        raise Rejected, "Stop the timer before editing this session." if session.running?
        raise Rejected, "Enter a valid start and end time. Times skipped by a clock change do not exist." unless started_at && ended_at
        raise Rejected, "The session cannot end in the future." if ended_at > Time.current

        session.assign_attributes(course_id: course_id, started_at: started_at, ended_at: ended_at, note: note)
        save(session)
      end
    end
  end
end
