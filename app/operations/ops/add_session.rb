module Ops
  # Study the timer missed, entered by the owner.
  class AddSession < SaveSession
    def call(course_id:, started_at:, ended_at:, note: nil)
      require_owner!
      transaction do
        raise Rejected, "Choose an active course." unless Course.active.exists?(id: course_id)

        save_session(StudySession.new(source: :manual), course_id:, started_at:, ended_at:, note:)
      end
    end
  end
end
