module Ops
  class UpsertCourse < Command
    def call(course_id: nil, **attributes)
      require_owner_or_client! if attributes.key?(:archived_at)
      if @actor.start_with?("agent:") && attributes[:name].to_s.length > 120
        raise Rejected, "Use a course name of 120 characters or fewer."
      end

      transaction do
        course = course_id ? Course.find(course_id) : Course.new
        created = course.new_record?
        attrs = attributes.slice(:name, :color, :brief_md, :archived_at)
        attrs[:color] = CoursePalette.next_color if created && !attrs.key?(:color)
        course.assign_attributes(attrs)
        if course.archived_at && course.will_save_change_to_archived_at? && course.study_sessions.running.exists?
          raise Rejected, "Stop the course timer before archiving."
        end
        save(course)
        save(course.lists.new(name: "Loose", display: "checklist", position: 0)) if created
        course
      end
    end
  end
end
