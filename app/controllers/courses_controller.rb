class CoursesController < ApplicationController
  layout "app"

  # Weeks of study time on the course page.
  WEEKS = 8

  before_action :load_course, only: %i[ show edit update archive ]

  def index
    @overview = TermOverview.new(Current.user)
    @archived = Course.where.not(archived_at: nil).order(:name)
  end

  def show
    @overview = TermOverview.new(Current.user, courses: [ @course ])
    @palette = CoursePalette.new
    @intake_event = Event.course_intakes.where(entity_id: @course.id).where.missing(:reversal).order(id: :desc).first
    @study_day = @overview.study_day
    @weeks = StudyWeek.recent(WEEKS, study_day: @study_day, date: @overview.date, course: @course)
    @lists = @course.lists.active.order(:position, :id).to_a

    items = Item.where(list_id: @lists.map(&:id), archived_at: nil).includes(:commitment).order(:position, :id).to_a
    items_by_list = items.group_by(&:list_id)
    @facts = @lists.index_with do |list|
      ListFacts.new(list: list, today: @overview.date, items: items_by_list.fetch(list.id, []))
    end

    commitments = @course.commitments.includes(evidence_links: [ :item, :submission ]).by_cutoff(@study_day)
    @commitments, resolved = commitments.partition { |commitment| commitment.outcome.nil? }
    @resolved = resolved.reverse
  end

  def new
    @course = Course.new
  end

  def create
    @course = Course.new
    course = Ops::UpsertCourse.call(actor: "owner", **submitted)
    broadcast_today
    redirect_to course_path(course), notice: "Course added.", status: :see_other
  rescue ActiveRecord::RecordInvalid, Ops::Command::Rejected => error
    render_error(:new, error)
  end

  def edit
  end

  def update
    Ops::UpsertCourse.call(actor: "owner", course_id: @course.id, **submitted)
    broadcast_today
    redirect_to course_path(@course), notice: "Course updated.", status: :see_other
  rescue ActiveRecord::RecordInvalid, Ops::Command::Rejected => error
    render_error(:edit, error)
  end

  def archive
    archived = params.expect(:archived) == "1"
    Ops::SetCourseArchived.call(actor: "owner", course_id: @course.id, archived:)
    broadcast_today
    redirect_to (archived ? courses_path : course_path(@course)), status: :see_other,
      notice: archived ? "#{@course.name} is archived. Its history stays." : "#{@course.name} is active again."
  rescue Ops::Command::Rejected => error
    redirect_to edit_course_path(@course), alert: error.message, status: :see_other
  end

  private
    def load_course
      @course = Course.find(params[:id])
    end

    # The form asks for hours. Anything that isn't a number reaches the model's validation as 0.
    def submitted
      form = params.expect(course: %i[ name weekly_hours brief_md ])
      hours = form[:weekly_hours].presence
      { name: form[:name].to_s, brief_md: form[:brief_md].to_s,
        weekly_minutes: hours && (Float(hours, exception: false).to_f.clamp(-1, 1000) * 60).round }
    end

    def render_error(template, error)
      @course.assign_attributes(submitted)
      flash.now.alert = error.message
      render template, status: :unprocessable_entity
    end
end
