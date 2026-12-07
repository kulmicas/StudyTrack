module Ops
  class SaveCheckIn < Command
    def call(study_date:, **fields)
      transaction do
        study_day = StudyDay.new(User.sole)
        raise Rejected, "Choose today or a past study day." if study_date > study_day.date_at

        check_in = CheckIn.find_or_initialize_by(study_date:)
        # An integration relays the owner's own answers (their agent asked them), so it records the
        # same fields the owner does and is attributed as the client in the check-in and event log.
        if @actor == "owner" || @actor.start_with?("client:")
          raise ArgumentError unless (fields.keys - CheckIn::OWNER_FIELDS).empty?

          check_in.assign_attributes(fields)
          if check_in.my_rating.nil? || check_in.tomorrow_load.blank?
            raise Rejected, "Choose a self-grade and tomorrow’s load."
          end
          check_in.created_by ||= @actor
          check_in.plan_snapshot ||= CheckInFacts.new(study_day:, date: study_date).snapshot
          check_in.agent_summary_md = nil if check_in.changed?
        else
          raise Rejected, "Save the owner's check-in first." if check_in.new_record?
          raise ArgumentError unless fields.keys == [ :agent_summary_md ]

          check_in.assign_attributes(fields)
        end
        save(check_in)
      end
    end
  end
end
