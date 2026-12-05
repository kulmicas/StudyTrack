require "test_helper"

class DatabaseRestoreTest < ActiveSupport::TestCase
  include ActiveSupport::Testing::ConstantStubbing

  setup do
    User.create!(id: 1, timezone: "Europe/Helsinki")
    Ops::UpsertCourse.call(actor: "owner", name: "In the backup", color: "#638278")

    @directory = Pathname(Dir.mktmpdir("studytrack-restore"))
    @live = @directory.join("development.sqlite3")
    @backup = @directory.join("backup.sqlite3")
    @pending = @directory.join("restore/pending.sqlite3")
    @manifest = @directory.join("restore/pending.json")
    @restore = DatabaseRestore.new(path: @live)
    @backup.binwrite(ApplicationRecord.connection.raw_connection.serialize)
    FileUtils.cp(@backup, @live)
    SQLite3::Database.new(@live.to_s) { |db| db.execute("UPDATE courses SET name = 'Before restore'") }
  end

  teardown do
    FileUtils.remove_entry(@directory)
  end

  test "staging records a restore generation and boot keeps a safeguard with committed WAL data" do
    @restore.stage!(@backup.to_s)
    assert_nil generation(@live)
    staged_generation = generation(@pending)
    assert_match(/\A[0-9a-f]{64}\z/, staged_generation)

    # A process exit leaves committed WAL data for startup to recover.
    pid = fork do
      SQLite3::Database.new(@live.to_s) do |db|
        db.execute("PRAGMA journal_mode = WAL")
        db.execute("UPDATE courses SET name = 'Committed to WAL'")
        exit! 0
      end
    end
    _, status = Process.wait2(pid)
    assert_predicate status, :success?
    assert File.exist?("#{@live}-wal")

    stub_const(StudytrackDatabaseLock, :PATH, @directory.join("database.lock")) do
      StudytrackDatabaseLock.with_lock { @restore.apply! }
    end

    assert_equal "In the backup", scalar(@live, "SELECT name FROM courses")
    assert_equal staged_generation, generation(@live)
    assert_equal "Committed to WAL", scalar(safeguards.fetch(0), "SELECT name FROM courses")
    assert_equal "notice", @restore.result.fetch("kind")
    assert_not @manifest.exist?
    assert_not @pending.exist?
    assert_not File.exist?("#{@live}-wal")
    assert_not File.exist?("#{@live}-shm")
  end

  test "reapplying an interrupted activation preserves the original safeguard" do
    @restore.stage!(@backup.to_s)
    manifest = @manifest.read
    @restore.apply!
    @manifest.write(manifest)

    @restore.apply!

    assert_equal 1, safeguards.size
    assert_equal "Before restore", scalar(safeguards.fetch(0), "SELECT name FROM courses")
    assert_equal "notice", @restore.result.fetch("kind")
    assert_not @manifest.exist?
  end

  test "a damaged staged file fails at boot and preserves the current database" do
    @restore.stage!(@backup.to_s)
    @pending.binwrite("damaged")

    @restore.apply!

    assert_equal "Before restore", scalar(@live, "SELECT name FROM courses")
    assert_empty safeguards
    assert_equal "alert", @restore.result.fetch("kind")
    assert_match(/staged file was changed or damaged/, @restore.result.fetch("message"))
    assert_not @manifest.exist?
  end

  test "a busy WAL checkpoint stops activation and keeps committed writes" do
    @restore.stage!(@backup.to_s)
    SQLite3::Database.open(@live.to_s) do |reader|
      reader.execute("PRAGMA journal_mode = WAL")
      reader.transaction do
        assert_equal "Before restore", reader.get_first_value("SELECT name FROM courses")
        SQLite3::Database.open(@live.to_s) { |writer| writer.execute("UPDATE courses SET name = 'Committed to WAL'") }

        @restore.apply!

        assert_equal "alert", @restore.result.fetch("kind")
        assert_match(/database is still in use/, @restore.result.fetch("message"))
        assert_equal "Committed to WAL", scalar(@live, "SELECT name FROM courses")
        assert File.exist?("#{@live}-wal")
      end
    end
  end

  test "a replacement that cannot be synced is rolled back before boot continues" do
    @restore.stage!(@backup.to_s)
    fail_sync_after_swap

    @restore.apply!

    assert_equal "Before restore", scalar(@live, "SELECT name FROM courses")
    assert_equal "Before restore", scalar(safeguards.fetch(0), "SELECT name FROM courses")
    assert_equal "alert", @restore.result.fetch("kind")
    assert_match(/previous data is still in place/, @restore.result.fetch("message"))
  end

  test "a failed rollback reports the path to the preserved safeguard" do
    @restore.stage!(@backup.to_s)
    fail_sync_after_swap
    live = @live
    @restore.define_singleton_method(:atomic_write) do |path, &block|
      raise Errno::ENOSPC if path == live

      super(path, &block)
    end

    @restore.apply!

    safeguard = safeguards.fetch(0)
    assert_equal "Before restore", scalar(safeguard, "SELECT name FROM courses")
    assert_equal "alert", @restore.result.fetch("kind")
    assert_match(/could not be rolled back/, @restore.result.fetch("message"))
    assert_includes @restore.result.fetch("message"), safeguard.basename.to_s
  end

  private
    def fail_sync_after_swap
      live = @live
      @restore.define_singleton_method(:sync_directory) do |path|
        if !@sync_failed && path == live.dirname && !@pending.exist?
          @sync_failed = true
          raise Errno::EIO
        end
        super(path)
      end
    end

    def safeguards
      @directory.glob("*.before-restore-*.sqlite3")
    end

    def generation(path)
      scalar(path, "SELECT value FROM ar_internal_metadata WHERE key = '#{DatabaseRestore::GENERATION_KEY}'")
    end

    def scalar(path, query)
      SQLite3::Database.open(path.to_s, readonly: true) { |db| db.get_first_value(query) }
    end
end
