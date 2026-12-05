module Ops
  class UpdateStudyDay < Command
    def call(owner:, timezone:, rollover_hour:)
      require_owner!
      transaction do
        owner.reload
        owner.assign_attributes(timezone: timezone.to_s.strip, rollover_hour:)
        save(owner)
      end
    end
  end
end
