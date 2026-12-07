module Api
  module V1
    # Standing preferences StudyTrack's planning respects (off-days, priorities, pacing limits).
    class PreferencesController < BaseController
      before_action -> { require_scope!("preferences:write") }

      def create
        fields = body_fields(label: :string)
        require_fields!(fields, :label)
        key = idempotency_key or return

        idempotent_write(key) do
          preference = Ops::UpsertPreference.call(actor: integration_actor, label: fields[:label])
          [ 201, write_response("preference", preference_data(preference)) ]
        end
      end

      def update
        cursor = expected_event_id or return
        fields = body_fields(label: :string)
        require_fields!(fields, :label)
        key = idempotency_key or return

        idempotent_write(key) do
          preference = StudyPreference.active.find(path_id)
          check_expected_event!(cursor, [ "StudyPreference", preference.id ])
          preference = Ops::UpsertPreference.call(actor: integration_actor, preference_id: preference.id, label: fields[:label])
          [ 200, write_response("preference", preference_data(preference)) ]
        end
      end

      def destroy
        cursor = expected_event_id or return
        key = idempotency_key or return

        idempotent_write(key) do
          preference = StudyPreference.active.find(path_id)
          check_expected_event!(cursor, [ "StudyPreference", preference.id ])
          Ops::RemovePreference.call(actor: integration_actor, preference_id: preference.id)
          [ 200, write_response("removed", { "type" => "preference", "id" => preference.id }) ]
        end
      end

      private
        def preference_data(preference)
          { "id" => preference.id, "label" => preference.label }
        end
    end
  end
end
