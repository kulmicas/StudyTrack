module Ops
  class RemovePreference < Command
    def call(preference_id:)
      transaction do
        record = StudyPreference.active.find(preference_id)
        record.archived_at = Time.current
        save(record)
      end
    end
  end
end
