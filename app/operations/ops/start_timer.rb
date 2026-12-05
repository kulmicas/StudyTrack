module Ops
  class StartTimer < Command
    def call(course_id:)
      require_owner_or_client!
      transaction do
        raise Rejected, "A timer is already running." if StudySession.running.exists?

        course = Course.active.find_by(id: course_id)
        raise Rejected, "Choose an active course to start a timer." unless course

        save(StudySession.new(course: course, started_at: Time.current, source: :timer))
      end
    end
  end
end
