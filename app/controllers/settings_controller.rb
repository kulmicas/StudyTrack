class SettingsController < ApplicationController
  layout "app"

  def show
    @owner = Current.user
    load_settings_extras(@owner)
    if (result = DatabaseRestore.new.result)
      flash.now[result.fetch("kind")] = result.fetch("message")
    end
  end

  def update
    attributes = params.expect(user: %i[ai_provider ai_model ai_api_key ai_replan_model ai_setup_model])
    Ops::ConfigureAi.call(actor: "owner", owner: Current.user, provider: attributes[:ai_provider],
      model: attributes[:ai_model], key: attributes[:ai_api_key],
      replan_model: attributes[:ai_replan_model], setup_model: attributes[:ai_setup_model])
    redirect_to settings_path, notice: "AI settings saved.", status: :see_other
  rescue Ops::Command::Rejected => error
    @owner = Current.user.dup
    @owner.assign_attributes(attributes.except(:ai_api_key))
    load_settings_extras(Current.user)
    flash.now.alert = error.message
    render :show, status: :unprocessable_entity
  end

  def study_day
    attributes = params.expect(user: %i[timezone rollover_hour])
    Ops::UpdateStudyDay.call(actor: "owner", owner: Current.user,
      timezone: attributes[:timezone], rollover_hour: attributes[:rollover_hour])
    later = StudyDay.new(Current.user.reload).hours_at(Time.current).ends_at
    redirect_to settings_path, status: :see_other,
      notice: later ? "Study day settings saved. They apply from your next study day." : "Study day settings saved."
  rescue ActiveRecord::RecordInvalid => error
    @owner = error.record.dup
    Current.user.reload
    load_settings_extras(Current.user)
    flash.now.alert = error.record.errors.full_messages.to_sentence
    render :show, status: :unprocessable_entity
  rescue Ops::Command::Rejected => error
    @owner = Current.user
    load_settings_extras(Current.user)
    flash.now.alert = error.message
    render :show, status: :unprocessable_entity
  end

  def tour
    dismissed = params[:dismissed] != "0"
    Ops::UpdateTour.call(actor: "owner", owner: Current.user, dismissed:)
    redirect_to(dismissed ? root_path : root_path(tour: 1), status: :see_other)
  end

  def create_integration_token
    return create_muse_token if params[:preset] == "muse"

    attributes = params.expect(integration_token: [ :name, scopes: [] ])
    @new_integration_secret = Ops::CreateIntegrationToken.call(actor: "owner", name: attributes[:name], scopes: attributes[:scopes])
    no_store
    render_integration_settings(status: :created)
  rescue ActiveRecord::RecordInvalid => error
    @integration_token_form = error.record
    render_integration_settings(status: :unprocessable_entity)
  end

  def revoke_integration_token
    Ops::RevokeIntegrationToken.call(actor: "owner", id: params[:id])
    redirect_to settings_path(anchor: "settings-integrations"), notice: "Integration token revoked.", status: :see_other
  end

  def export
    export = DataExport.new.call
    send_data export.to_json, filename: "studytrack-#{Date.current.iso8601}.json",
      type: "application/json", disposition: "attachment"
  end

  def restore
    Ops::RestoreBackup.call(actor: "owner", upload: params[:file], confirmation: params[:confirmation])
    @owner = Current.user
    load_settings_extras(@owner)
    @restoring = true
    render :show, status: :accepted
    if (puma_pid = ENV["STUDYTRACK_PUMA_PID"])
      request.env.fetch("rack.response_finished") << ->(*) { Process.kill("INT", Integer(puma_pid)) }
    end
  rescue Ops::Command::Rejected => error
    redirect_to settings_path, alert: error.message, status: :see_other
  end

  def reset
    safeguard = Ops::FactoryReset.call(actor: "owner", confirmation: params[:confirmation])
    reset_session
    redirect_to setup_path, notice: "StudyTrack has been reset. A safety backup (#{safeguard.basename}) was saved in storage.", status: :see_other
  rescue Ops::Command::Rejected => error
    redirect_to settings_path, alert: error.message, status: :see_other
  end

  private
    # The "Connect your Muse" preset: a token named muse with read and context:write, plus any of
    # the optional scopes the owner ticked. The API itself stays agent-neutral.
    def create_muse_token
      optional = Array(params.dig(:integration_token, :scopes)) & IntegrationsHelper::MUSE_OPTIONAL_SCOPES
      @muse_selected_scopes = optional
      @new_integration_secret = Ops::CreateIntegrationToken.call(actor: "owner", name: IntegrationsHelper::MUSE_TOKEN_NAME,
        scopes: IntegrationsHelper::MUSE_RECOMMENDED_SCOPES + optional)
      @new_secret_preset = "muse"
      no_store
      render_integration_settings(status: :created)
    rescue ActiveRecord::RecordInvalid
      @muse_error = "A token named muse already exists. Revoke it below, then connect again."
      render_integration_settings(status: :unprocessable_entity)
    end

    def render_integration_settings(status:)
      @owner = Current.user
      load_settings_extras(@owner)
      render :show, status:
    end

    def load_settings_extras(owner)
      @automatic_backups = AutomaticBackups.new.all
      @ai_usage = AiUsage.summary(study_day: StudyDay.new(owner))
      @preferences = StudyPreference.active.order(:id)
      @context_feeds = ExternalContextFeed.recent_first.limit(ExternalContextFeed::MAX_ACTIVE)
      @integration_tokens = IntegrationToken.order(:name)
      @muse_token = @integration_tokens.find { |token| token.name == IntegrationsHelper::MUSE_TOKEN_NAME }
      @integration_token_form ||= IntegrationToken.new(scopes: [ "read" ])
    end
end
