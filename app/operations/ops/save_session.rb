module Ops
  # Shared by the two ways the owner enters a session's times: adding one and correcting one.
  class SaveSession < Command
    private
      def save_session(session, course_id:, started_at:, ended_at:, note:)
        raise Rejected, "Enter a valid start and end time. Times skipped by a clock change do not exist." unless started_at && ended_at
        raise Rejected, "The session cannot end in the future." if ended_at > Time.current

        session.assign_attributes(course_id:, started_at:, ended_at:, note:)
        save(session)
      end
  end
end
