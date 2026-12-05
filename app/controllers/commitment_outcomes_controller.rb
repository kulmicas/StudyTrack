class CommitmentOutcomesController < ApplicationController
  def update
    commitment = Commitment.find(params[:commitment_id])
    Ops::SetCommitmentOutcome.call(actor: "owner", commitment_id: commitment.id,
      outcome: params.expect(:outcome))
    broadcast_today
    redirect_back fallback_location: course_path(commitment.course_id), notice: "Commitment updated.", status: :see_other
  rescue ActiveRecord::RecordInvalid, Ops::Command::Rejected => error
    redirect_back fallback_location: course_path(commitment.course_id), alert: error.message, status: :see_other
  end
end
