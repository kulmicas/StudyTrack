module Api
  module V1
    class StateController < BaseController
      before_action -> { require_scope!("read") }

      def show
        snapshot = ApplicationRecord.transaction do
          now = Time.current
          study_day = StudyDay.new(Current.user.reload)
          date = study_day.date_at(now)
          plan = DayPlan.for_date(date)
          activity = DayActivity.new(study_day:, date:, now:)
          running = StudySession.running.first
          allocations = plan.allocations.pluck(:course_id, :minutes).to_h
          relevant_ids = allocations.keys | activity.seconds_by_course.keys | Array(running&.course_id)
          courses = Course.active.or(Course.where(id: relevant_ids)).order(:name, :id)

          {
            study_date: date.iso8601,
            day_state: plan.state(activity:),
            rollover_at: study_day.boundary(date + 1).utc.iso8601,
            courses: courses.map do |course|
              { id: course.id, name: course.name, planned_minutes: allocations.fetch(course.id, 0),
                recorded_minutes: activity.minutes_for(course) }
            end,
            running_timer: running && timer_data(running),
            event_id: Event.maximum(:id) || 0
          }
        end
        render json: snapshot
      end
    end
  end
end
