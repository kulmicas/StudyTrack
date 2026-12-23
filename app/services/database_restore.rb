require "digest"
require "open3"
require "tempfile"

class DatabaseRestore
  class RollbackFailed < StandardError; end

  GENERATION_KEY = "studytrack_restore_generation"
  SUCCESS = "Backup restored."
  FAILURE = "The backup could not be restored. Your previous data is still in place."
  ROLLBACK_FAILURE = "The restore could not be rolled back. The previous database is saved as %s."

  def initialize(path: ApplicationRecord.connection_db_config.database)
    @database = Rails.root.join(path).expand_path
    directory_name = %w[production.sqlite3 development.sqlite3].include?(@database.basename.to_s) ? "restore" : "#{@database.basename}.restore"
    @directory = @database.dirname.join(directory_name)
    @pending = @directory.join("pending.sqlite3")
    @manifest = @directory.join("pending.json")
    @result = @directory.join("result.json")
  end

  def stage!(source)
    BackupFile.check_upload!(source)

    synchronize do
      raise BackupFile::Invalid, "A restore is already waiting for StudyTrack to restart." if @manifest.exist?

      sync_directory(@directory.dirname)
      generation = SecureRandom.hex(32)
      atomic_write(@pending) do |file|
        FileUtils.cp(source, file)
        migrate!(file) if open_database(file) { |candidate| BackupFile.outdated?(candidate) }
        open_database(file) do |candidate|
          candidate.transaction do
            ApplicationRecord.with_connection { |connection| BackupFile.validate!(candidate, against: connection.raw_connection) }
            # Restoring a snapshot must never reactivate a revoked credential.
            candidate.execute("DELETE FROM integration_tokens")
            # Stored replays belong to the revoked tokens' clients.
            if candidate.get_first_value("SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = 'api_idempotency_keys'")
              candidate.execute("DELETE FROM api_idempotency_keys")
            end
            record_generation!(candidate, generation)
          end
          unless candidate.get_first_value("PRAGMA journal_mode = DELETE") == "delete"
            raise BackupFile::Invalid, "The backup could not be saved as a standalone SQLite file."
          end
        end
      end
      write_json(@manifest, database: @database.basename.to_s, generation: generation, sha256: Digest::SHA256.file(@pending).hexdigest)
    end
  rescue SystemCallError, IOError, SQLite3::Exception => error
    Rails.logger.error("Could not stage StudyTrack restore: #{error.class}")
    raise BackupFile::Invalid, "The backup could not be staged. Check the available storage and try again."
  end

  # Called only by the startup task while it owns the Puma lifetime lock.
  def apply!
    return unless @manifest.exist?

    synchronize do
      return unless @manifest.exist?

      activate_pending!
    end
  end

  def result
    read_json(@result) if @result.exist?
  rescue JSON::ParserError, SystemCallError, IOError
    nil
  end

  private
    # Brings a backup from an earlier version up to this one, on the copy. In a process of its own,
    # because migrations run on Rails' primary connection and this one belongs to the live database.
    def migrate!(file)
      environment = { "RAILS_ENV" => Rails.env, "DATABASE_URL" => "sqlite3:#{ERB::Util.url_encode(file.to_s).gsub("%2F", "/")}" }
      output, status = Open3.capture2e(environment, RbConfig.ruby, Rails.root.join("bin/rails").to_s, "studytrack:migrate_backup",
        chdir: Rails.root.to_s)
      return if status.success?

      Rails.logger.error("Could not update a StudyTrack backup: #{output.last(2000)}")
      raise BackupFile::Invalid, "That backup is from an earlier version of StudyTrack and could not be updated to this one."
    end

    def activate_pending!
      manifest = read_json(@manifest)
      generation = manifest.fetch("generation")
      unless manifest.fetch("database") == @database.basename.to_s && generation.match?(/\A[0-9a-f]{64}\z/)
        raise BackupFile::Invalid, "The pending restore belongs to another database."
      end

      safeguard = @database.sub_ext(".before-restore-#{generation}.sqlite3")

      # A boot interrupted after the rename can finish recording the result without
      # taking a new safeguard or replacing the database a second time.
      unless installed?(generation)
        verify_pending!(manifest.fetch("sha256"))
        safeguard_current!(safeguard)
        activate!
      end
      sync_activation!(safeguard)

      complete!(kind: "notice", message: SUCCESS)
    rescue StandardError => error
      Rails.logger.error("StudyTrack restore failed: #{error.class}: #{error.message}")
      message = case error
      when RollbackFailed then error.message
      when BackupFile::Invalid then "#{FAILURE} #{error.message}"
      else FAILURE
      end
      complete!(kind: "alert", message: message)
    end

    def installed?(generation)
      open_database(@database, readonly: true) do |database|
        database.get_first_value("SELECT value FROM ar_internal_metadata WHERE key = ?", [ GENERATION_KEY ]) == generation
      end
    end

    def verify_pending!(sha256)
      unless Digest::SHA256.file(@pending).hexdigest == sha256
        raise BackupFile::Invalid, "The staged file was changed or damaged. Upload the backup again."
      end

      open_database(@database, readonly: true) do |current|
        open_database(@pending, readonly: true) do |candidate|
          BackupFile.validate!(candidate, against: current)
        end
      end
    end

    def record_generation!(candidate, generation)
      candidate.execute(<<~SQL, [ GENERATION_KEY, generation ])
        INSERT INTO ar_internal_metadata (key, value, created_at, updated_at)
        VALUES (?, ?, CURRENT_TIMESTAMP, CURRENT_TIMESTAMP)
        ON CONFLICT(key) DO UPDATE SET value = excluded.value, updated_at = excluded.updated_at
      SQL
    end

    def safeguard_current!(safeguard)
      atomic_write(safeguard) do |file|
        open_database(@database) do |database|
          database.execute("VACUUM INTO ?", [ file.to_s ])
          busy, = database.get_first_row("PRAGMA wal_checkpoint(TRUNCATE)")
          raise BackupFile::Invalid, "The current database is still in use." unless busy.zero?
        end
      end
    end

    def activate!
      # The old WAL is fully checkpointed. Remove its sidecars before the rename
      # so even a power loss cannot attach an old WAL to the replacement.
      %w[-wal -shm -journal].each do |suffix|
        sidecar = Pathname("#{@database}#{suffix}")
        sidecar.delete if sidecar.exist?
      end
      sync_directory(@database.dirname)
      File.rename(@pending, @database)
    end

    def sync_activation!(safeguard)
      sync_directory(@database.dirname)
      sync_directory(@directory)
    rescue SystemCallError, IOError
      rollback!(safeguard)
      raise
    end

    def rollback!(safeguard)
      atomic_write(@database) { |file| FileUtils.cp(safeguard, file) }
    rescue SystemCallError, IOError => error
      Rails.logger.error("StudyTrack restore rollback failed: #{error.class}: #{error.message}")
      raise RollbackFailed, format(ROLLBACK_FAILURE, safeguard.basename)
    end

    def complete!(kind:, message:)
      write_json(@result, kind: kind, message: message)
      @manifest.delete
      sync_directory(@directory)
      @pending.delete if @pending.exist?
    rescue SystemCallError, IOError => error
      Rails.logger.error("Could not record the StudyTrack restore result: #{error.class}: #{error.message}")
    end

    def synchronize
      FileUtils.mkdir_p(@directory, mode: 0o700)
      File.open(@directory.join("restore.lock"), File::RDWR | File::CREAT, 0o600) do |lock|
        lock.flock(File::LOCK_EX)
        yield
      end
    end

    def open_database(path, readonly: false)
      SQLite3::Database.open(path.to_s, readonly: readonly) do |database|
        database.busy_timeout = 1000
        database.execute("PRAGMA trusted_schema = OFF")
        yield database
      end
    end

    def atomic_write(destination)
      Tempfile.create(".restore-", destination.dirname.to_s) do |temporary|
        path = Pathname(temporary.path)
        temporary.close
        yield path
        File.chmod(0o600, path)
        path.open("rb", &:fsync)
        File.rename(path, destination)
        sync_directory(destination.dirname)
      end
    end

    def sync_directory(path)
      path.open("rb", &:fsync)
    end

    def write_json(path, **value)
      atomic_write(path) { |file| file.write(JSON.generate(value)) }
    end

    def read_json(path)
      JSON.parse(path.read)
    end
end
