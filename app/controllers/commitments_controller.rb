# Adding and correcting deadlines by hand. Outcomes are recorded where the deadline is shown
# (commitment_outcomes); deleting is for duplicates and mistakes.
class CommitmentsController < ApplicationController
  layout "app"

  FIELDS = %i[ title kind due_on due_time note ].freeze

  before_action :load_commitment, only: %i[ edit update destroy ]
  before_action :load_courses, only: %i[ new create ]

  def new
    @commitment = Commitment.new(course: @courses.find_by(id: params[:course_id]), kind: "submission")
  end

  def create
    @commitment = Commitment.new
    commitment = Ops::UpsertCommitment.call(actor: "owner", course_id: form[:course_id], **submitted)
    broadcast_today
    redirect_to course_path(commitment.course_id), notice: "Deadline added.", status: :see_other
  rescue ActiveRecord::RecordInvalid, ActiveRecord::RecordNotFound, Ops::Command::Rejected => error
    @commitment.course = @courses.find_by(id: form[:course_id])
    render_error(:new, error)
  end

  def edit
  end

  def update
    Ops::UpsertCommitment.call(actor: "owner", course_id: @commitment.course_id, commitment_id: @commitment.id, **submitted)
    broadcast_today
    redirect_to course_path(@commitment.course_id), notice: "Deadline updated.", status: :see_other
  rescue ActiveRecord::RecordInvalid, Ops::Command::Rejected => error
    render_error(:edit, error)
  end

  def destroy
    Ops::DeleteCommitment.call(actor: "owner", commitment_id: @commitment.id)
    broadcast_today
    redirect_to course_path(@commitment.course_id), notice: "Deadline deleted.", status: :see_other
  rescue Ops::Command::Rejected => error
    redirect_to edit_commitment_path(@commitment), alert: error.message, status: :see_other
  end

  private
    def load_commitment
      @commitment = Commitment.find(params[:id])
    end

    def load_courses
      @courses = Course.active.order(:name)
    end

    def form = @form ||= params.expect(commitment: [ :course_id, *FIELDS ])
    def submitted = form.slice(*FIELDS).to_h.symbolize_keys

    def render_error(template, error)
      @commitment.assign_attributes(submitted)
      flash.now.alert = case error
      when ActiveRecord::RecordNotFound then "Choose a course for this deadline."
      when Ops::UpsertCommitment::Duplicate
        "#{error.existing.course.name} already has “#{error.existing.title}” due #{error.existing.due_on.strftime("%-d %b")}."
      else error.message
      end
      render template, status: :unprocessable_entity
    end
end
