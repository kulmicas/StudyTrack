module Ops
  class FactoryReset < Command
    CONFIRMATION = "RESET"
    MODELS = [
      AiUsage, StudyPreference, ExternalContextFeed, ApiIdempotencyKey, IntegrationToken, Event, CheckIn, AgentConfirmation, AgentTurn, AgentConversation,
      CommitmentEvidence, ProgressMark, Item, List, Commitment,
      StudySession, Allocation, DayPlan, Course, User
    ].freeze

    def call(confirmation:, database_path: ApplicationRecord.connection_db_config.database)
      require_owner!
      unless confirmation.to_s.strip == CONFIRMATION
        raise Rejected, "Type RESET to confirm that you want to erase everything in StudyTrack."
      end

      safeguard = save_snapshot!(Rails.root.join(database_path).expand_path)
      transaction do
        MODELS.each(&:delete_all)
      end
      safeguard
    rescue SystemCallError, IOError, SQLite3::Exception => error
      Rails.logger.error("StudyTrack factory reset failed: #{error.class}")
      raise Rejected, "Could not save a safety backup before resetting. Nothing was erased.", cause: nil
    end

    private
      def save_snapshot!(database)
        stamp = Time.current.utc.strftime("%Y%m%d%H%M%S")
        basename = database.basename.to_s.delete_suffix(".sqlite3")
        safeguard = database.dirname.join("#{basename}.before-reset-#{stamp}-#{SecureRandom.hex(4)}.sqlite3")
        temporary = database.dirname.join(".before-reset-#{SecureRandom.hex(8)}.sqlite3")
        ApplicationRecord.with_connection do |connection|
          connection.execute("VACUUM INTO #{connection.quote(temporary.to_s)}")
        end
        File.chmod(0o600, temporary)
        temporary.open("rb", &:fsync)
        File.rename(temporary, safeguard)
        database.dirname.open("rb", &:fsync)
        safeguard
      ensure
        temporary&.delete if temporary&.exist?
      end
  end
end
