module Ops
  class UpsertPreference < Command
    def call(label:, preference_id: nil)
      clean = label.to_s.gsub(/\s+/, " ").strip
      raise Rejected, "Write a short preference first." if clean.empty?
      raise Rejected, "Keep preferences under #{StudyPreference::MAX_LABEL_LENGTH} characters." if clean.length > StudyPreference::MAX_LABEL_LENGTH

      transaction do
        if preference_id
          record = StudyPreference.active.find(preference_id)
          record.label = clean
          return save(record)
        end

        existing = StudyPreference.active.find_by("LOWER(label) = ?", clean.downcase)
        return existing if existing

        if StudyPreference.active.count >= StudyPreference::MAX_ACTIVE
          raise Rejected, "You can keep up to #{StudyPreference::MAX_ACTIVE} standing preferences. Remove an older one first."
        end

        save(StudyPreference.new(label: clean))
      end
    end
  end
end
