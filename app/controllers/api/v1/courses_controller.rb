module Api
  module V1
    # Create and edit courses. Archiving hides a course and keeps its history; unarchive with archived: false.
    class CoursesController < BaseController
      before_action -> { require_scope!("coursework:write") }

      FIELDS = { name: :string, color: :string, brief_md: :text }.freeze

      def create
        fields = body_fields(FIELDS)
        require_fields!(fields, :name)
        key = idempotency_key or return

        idempotent_write(key) do
          course = Ops::UpsertCourse.call(actor: integration_actor, **fields)
          [ 201, write_response("course", course_data(course)) ]
        end
      end

      def update
        cursor = expected_event_id or return
        fields = body_fields(FIELDS.merge(archived: :boolean))
        if fields.key?(:archived)
          fields[:archived_at] = fields.delete(:archived) ? Time.current : nil
        end
        key = idempotency_key or return

        idempotent_write(key) do
          course = Course.find(path_id)
          check_expected_event!(cursor, [ "Course", course.id ])
          fields.delete(:archived_at) if fields.key?(:archived_at) && course.archived_at.present? == fields[:archived_at].present?
          course = Ops::UpsertCourse.call(actor: integration_actor, course_id: course.id, **fields)
          [ 200, write_response("course", course_data(course)) ]
        end
      end
    end
  end
end
