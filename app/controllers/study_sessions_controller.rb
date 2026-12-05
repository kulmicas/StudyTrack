class StudySessionsController < ApplicationController
  layout "app"

  before_action :load_session

  def edit
    redirect_to root_path, alert: "Stop the timer before editing this session." if @study_session.running?
  end

  def update
    @submitted = params.expect(study_session: %i[ course_id started_at ended_at note ])
    Ops::EditSession.call(
      actor: "owner", session_id: @study_session.id,
      course_id: @submitted[:course_id], started_at: @study_day.parse_instant(@submitted[:started_at], near: @study_session.started_at),
      ended_at: @study_day.parse_instant(@submitted[:ended_at], near: @study_session.ended_at), note: @submitted[:note]
    )
    broadcast_today
    redirect_to root_path, notice: "Session updated.", status: :see_other
  rescue ActiveRecord::RecordInvalid, Ops::Command::Rejected => error
    flash.now.alert = error.message
    render :edit, status: :unprocessable_entity
  end

  def destroy
    Ops::DeleteSession.call(actor: "owner", session_id: @study_session.id)
    broadcast_today
    redirect_to root_path, notice: "Session deleted.", status: :see_other
  rescue Ops::Command::Rejected => error
    redirect_to root_path, alert: error.message, status: :see_other
  end

  private
    def load_session
      @study_session = StudySession.find(params[:id])
      @study_day = StudyDay.new(Current.user)
    end
end
