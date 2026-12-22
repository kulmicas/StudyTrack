class TimersController < ApplicationController
  def create
    Ops::StartTimer.call(actor: "owner", course_id: params.expect(:course_id))
    broadcast_today
    redirect_to root_path, status: :see_other
  rescue ActiveRecord::RecordInvalid, Ops::Command::Rejected => error
    redirect_to root_path, alert: error.message, status: :see_other
  end

  def destroy
    session = Ops::StopTimer.call(actor: "owner", session_id: params.expect(:id))
    broadcast_today
    redirect_to session.long? ? edit_study_session_path(session) : root_path, status: :see_other
  rescue ActiveRecord::RecordInvalid, Ops::Command::Rejected => error
    redirect_to root_path, alert: error.message, status: :see_other
  end
end
