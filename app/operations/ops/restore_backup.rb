module Ops
  class RestoreBackup < Command
    CONFIRMATION = "RESTORE"

    def call(upload:, confirmation:)
      require_owner!
      unless confirmation.to_s.strip == CONFIRMATION
        raise Rejected, "Type RESTORE to confirm that this backup replaces everything in StudyTrack."
      end

      source = upload.respond_to?(:path) ? upload.path.to_s : ""
      DatabaseRestore.new.stage!(source)
    rescue BackupFile::Invalid => error
      raise Rejected, error.message
    end
  end
end
