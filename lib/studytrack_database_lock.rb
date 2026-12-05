module StudytrackDatabaseLock
  PATH = File.expand_path("../storage/database.lock", __dir__)

  def self.lock(mode)
    file = File.open(PATH, File::RDWR | File::CREAT, 0o600)
    return file if file.flock(mode | File::LOCK_NB)

    file.close
    abort "StudyTrack storage is in use. Stop Puma and its workers before starting StudyTrack or applying a restore."
  end

  # Keep the descriptor open in Puma and its forked workers, including Solid Queue.
  def self.hold!
    @server_lock ||= lock(File::LOCK_SH)
  end

  def self.with_lock
    file = lock(File::LOCK_EX)
    yield
  ensure
    file&.close
  end

  private_class_method :lock
end
