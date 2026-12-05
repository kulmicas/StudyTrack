class StudyPreferencesController < ApplicationController
  def create
    label = params.expect(study_preference: [ :label ]).fetch(:label)
    Ops::UpsertPreference.call(actor: "owner", label:)
    redirect_to settings_path(anchor: "settings-preferences-title"), notice: "Study preference saved.", status: :see_other
  rescue Ops::Command::Rejected, ActiveRecord::RecordInvalid => error
    redirect_to settings_path(anchor: "settings-preferences-title"), alert: error.message, status: :see_other
  end

  def destroy
    Ops::RemovePreference.call(actor: "owner", preference_id: Integer(params[:id], exception: false))
    redirect_to settings_path(anchor: "settings-preferences-title"), notice: "Study preference removed.", status: :see_other
  rescue ActiveRecord::RecordNotFound, Ops::Command::Rejected => error
    redirect_to settings_path(anchor: "settings-preferences-title"), alert: error.message, status: :see_other
  end
end
