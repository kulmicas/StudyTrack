module Api
  module V1
    # Create and edit courses. Archiving hides a course and keeps its history; unarchive with archived: false.
    class CoursesController < BaseController
      before_action -> { require_scope!("coursework:write") }

      FIELDS = { name: :string, color: :string, brief_md: :text, weekly_minutes: :nullable_integer }.freeze

      def create
        fields = body_fields(FIELDS)
        require_fields!(fields, :name)

        idempotent_write do
          course = Ops::UpsertCourse.call(actor: integration_actor, **fields)
          [ 201, write_response("course", course_data(course)) ]
        end
      end

      def update
        cursor = expected_event_id
        fields = body_fields(FIELDS.merge(archived: :boolean))
        archived = fields.delete(:archived)

        idempotent_write do
          course = Course.find(path_id)
          check_expected_event!(cursor, course)
          course = Ops::UpsertCourse.call(actor: integration_actor, course_id: course.id, **fields) if fields.any?
          course = Ops::SetCourseArchived.call(actor: integration_actor, course_id: course.id, archived:) unless archived.nil?
          [ 200, write_response("course", course_data(course)) ]
        end
      end
    end
  end
end
