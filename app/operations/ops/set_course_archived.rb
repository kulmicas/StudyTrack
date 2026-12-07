module Ops
  # Archives a course (hidden, history kept) or restores it. Archiving an archived course keeps its
  # original date. The owner and integrations can do either; StudyTrack's assistant can only
  # request an archive, and the owner confirms it.
  class SetCourseArchived < Command
    def call(course_id:, archived:, confirmed: false)
      raise Rejected, "Archiving a course requires owner confirmation." unless owner_or_client? || confirmed == true

      transaction do
        course = Course.find(course_id)
        return course if course.archived_at.present? == archived

        raise Rejected, "Stop the course timer before archiving." if archived && course.study_sessions.running.exists?

        course.archived_at = (Time.current if archived)
        save(course)
      end
    end
  end
end
