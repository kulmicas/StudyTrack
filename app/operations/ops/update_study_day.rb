module Ops
  class UpdateStudyDay < Command
    def call(owner:, timezone:, rollover_hour:)
      require_owner!
      transaction do
        owner.reload
        before = { timezone: owner.timezone, rollover_hour: owner.rollover_hour }
        owner.assign_attributes(timezone: timezone.to_s.strip, rollover_hour:)
        if owner.valid?
          after = { timezone: owner.timezone, rollover_hour: owner.rollover_hour }
          owner.assign_attributes(before)
          owner.past_study_days = used? ? StudyDay.history_after_change(owner, **after) : []
          owner.assign_attributes(after)
        end
        save(owner)
      end
    end

    private
      # Before anything is dated there is no history to keep, so a correction applies at once.
      def used? = StudySession.exists? || DayPlan.exists? || CheckIn.exists?
  end
end
