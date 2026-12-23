require "test_helper"
require "tmpdir"

class SettingsTest < ActionDispatch::IntegrationTest
  setup do
    @owner = User.create!(id: 1, timezone: "Europe/Helsinki")
    @course = Ops::UpsertCourse.call(actor: "owner", name: "Math", color: "#638278")
    @tmpdir = Dir.mktmpdir("studytrack-settings")
  end

  teardown do
    FileUtils.remove_entry(@tmpdir)
  end

  test "settings shows the owner's data tools" do
    get settings_path
    assert_response :success
    assert_select "h1", "Settings"
    assert_select "h2", "Your data"
    assert_select "a[href=?]", backup_path, text: /Download/
    assert_select "a[href=?]", export_settings_path, text: /Export/
    assert_select "form[action=?]", restore_settings_path
    assert_select "form[action=?]", reset_settings_path
    assert_select "input[name=file][type=file]"
    assert_select "input#restore_confirmation[name=confirmation]"
    assert_select "input#reset_confirmation[name=confirmation]"
  end

  test "settings uses the app shell" do
    get settings_path
    assert_response :success
    assert_select "title", "Settings · StudyTrack"
    assert_select "header", text: /Account/
    assert_select "main#main h1", "Settings"
    assert_select "aside nav[aria-label='Main navigation'] a[aria-current='page']", { count: 1, text: "Settings" }
    assert_select "aside a[href=?]", agent_chat_path(new: 1), text: "Ask StudyTrack"
    assert_select "button[aria-label='Open navigation'][aria-haspopup=dialog]", count: 1
    assert_select "template dialog[aria-label=Navigation]" do
      assert_select "button[aria-label='Close navigation'][autofocus]", count: 1
      assert_select "nav[aria-label='Main navigation'] a[aria-current='page']", { count: 1, text: "Settings" }
    end
    assert_select "link[rel=stylesheet][href*='tailwind']", count: 1
    assert_select "link[rel=stylesheet][href*='components']", count: 0
  end

  test "the sidebar shows upcoming course deadlines by actual cutoff in one query" do
    travel_to Time.utc(2026, 3, 9, 12)
    later = Date.new(2026, 3, 12)
    @course.commitments.create!(title: "Past", due_on: Date.new(2026, 3, 9), due_time: "12:00")
    @course.commitments.create!(title: "Finished", due_on: later - 1, outcome: "met")
    @course.commitments.create!(title: "Later cutoff", due_on: later, due_time: "12:00", due_timezone: "Pacific/Honolulu")
    @course.commitments.create!(title: "PS4", due_on: later, due_time: "13:00", due_timezone: "Europe/Helsinki")
    art = Course.create!(name: "Art", color: "#765432")
    archived = Course.create!(name: "Archived", color: "#123456", archived_at: Time.current)

    assert_queries_match(/FROM "(courses|commitments)"/, count: 1) { get settings_path }
    assert_response :success
    assert_select "aside nav[aria-label='My courses'] a[href=?]", course_path(@course) do
      assert_select "strong", "Math"
      assert_select "span[title=PS4]", text: /3 days\s*· PS4/
    end
    assert_select "aside nav[aria-label='My courses'] a[href=?]", course_path(art), text: /No deadline/
    assert_select "aside a[href=?]", course_path(archived), count: 0
  end

  test "the JSON export has the coursework and study records but no owner secrets" do
    get export_settings_path
    assert_response :success
    assert_equal "application/json", response.media_type
    assert_match(/attachment; filename="studytrack-\d{4}-\d{2}-\d{2}\.json"/, response.headers.fetch("Content-Disposition"))

    export = JSON.parse(response.body)
    assert_equal "StudyTrack", export.fetch("app")
    assert_equal [ "Math" ], export.fetch("courses").map { |course| course.fetch("name") }
    assert_equal 1, export.fetch("lists").size
    assert_equal [], export.fetch("allocations")
    assert_equal [], export.fetch("study_sessions")
    assert_not_includes export.keys, "users"
    assert_not_includes export.keys, "events"
  end

  test "restore needs the RESTORE confirmation before it touches the database" do
    backup = sqlite_backup

    assert_no_difference [ "Course.count", "User.count" ] do
      post restore_settings_path, params: { file: upload(backup), confirmation: "restore" }
    end
    assert_redirected_to settings_path
    assert_match(/Type RESTORE/, flash[:alert])
  end

  test "restore rejects files that are not StudyTrack database backups" do
    text = File.join(@tmpdir, "notes.sqlite3")
    File.write(text, "these are not the bytes you are looking for")
    reject_restore upload(text), /not a SQLite database/

    empty = File.join(@tmpdir, "empty.sqlite3")
    File.write(empty, "")
    reject_restore upload(empty), /empty/

    foreign = File.join(@tmpdir, "foreign.sqlite3")
    SQLite3::Database.new(foreign) { |database| database.execute("CREATE TABLE notes (body TEXT)") }
    reject_restore upload(foreign), /not a StudyTrack backup/
  end

  test "restore rejects a backup made by another schema version" do
    reject_restore upload(sqlite_backup(versions: [ "20200101000000" ])), /different version of StudyTrack/
  end

  test "a backup from an earlier version is updated and restored; a changed or newer one is refused" do
    versions = ApplicationRecord.connection_pool.migration_context.get_all_versions.sort.map(&:to_s)
    downgrade = "ALTER TABLE courses DROP COLUMN weekly_minutes"
    directory = Pathname(@tmpdir).join("older").tap(&:mkpath)
    restore = DatabaseRestore.new(path: directory.join("development.sqlite3"))

    restore.stage!(sqlite_backup(versions: versions[0...-1], sql: downgrade))
    SQLite3::Database.open(directory.join("restore/pending.sqlite3").to_s, readonly: true) do |staged|
      assert_equal "Math", staged.get_first_value("SELECT name FROM courses")
      assert_equal versions.last, staged.get_first_value("SELECT max(version) FROM schema_migrations")
    end

    { sqlite_backup(versions: versions[0...-1], sql: "#{downgrade}; ALTER TABLE users ADD COLUMN extra TEXT") => /database schema/,
      sqlite_backup(versions: versions[0...-1]) => /could not be updated/,
      sqlite_backup(versions: [ *versions, "20990101000000" ]) => /newer or different version/,
      sqlite_backup(versions: versions[0...-1], sql: "CREATE TRIGGER t AFTER INSERT ON courses BEGIN DELETE FROM users; END") => /not a StudyTrack backup/
    }.each do |backup, message|
      other = Pathname(@tmpdir).join(SecureRandom.hex(4)).tap(&:mkpath)
      error = assert_raises(BackupFile::Invalid) { DatabaseRestore.new(path: other.join("development.sqlite3")).stage!(backup) }
      assert_match message, error.message
    end
  end

  test "restore rejects a damaged database" do
    backup = sqlite_backup
    File.binwrite(backup, File.binread(backup, 100) + ("\0" * 4000))

    reject_restore upload(backup), /damaged|not a readable SQLite database/
  end

  test "restore rejects matching migration IDs with a different schema" do
    reject_restore upload(sqlite_backup(sql: "DROP TABLE solid_queue_jobs")), /database schema/
    reject_restore upload(sqlite_backup(sql: "DROP TABLE solid_cable_messages")), /database schema/
    reject_restore upload(sqlite_backup(sql: "DROP INDEX index_lists_on_course_id")), /database schema/
    reject_restore upload(sqlite_backup(sql: "ALTER TABLE users ADD COLUMN unexpected TEXT")), /database schema/
  end

  test "restore rejects broken foreign keys and missing owners" do
    reject_restore upload(sqlite_backup(sql: "UPDATE lists SET course_id = 999")), /missing references/
    reject_restore upload(sqlite_backup(sql: "DELETE FROM users")), /needs an owner/
  end

  test "restore rejects AI settings encrypted with a different key" do
    other_key = ActiveRecord::Encryption::Key.new(SecureRandom.random_bytes(32))
    other_keys = ActiveRecord::Encryption::KeyProvider.new([ other_key ])
    ciphertext = ActiveRecord::Encryption.encryptor.encrypt("test-model", key_provider: other_keys)
    copy = sqlite_backup
    SQLite3::Database.new(copy) { |db| db.execute("UPDATE users SET ai_model = ?", [ ciphertext ]) }

    reject_restore upload(copy), /original SECRET_KEY_BASE/
  end

  test "restore stages a genuine backup while keeping the live database active" do
    original_pid = ENV["STUDYTRACK_PUMA_PID"]
    @owner.update!(ai_provider: "openrouter", ai_model: "test-model", ai_api_key: "test-key")
    token = Ops::CreateIntegrationToken.call(actor: "owner", name: "widget", scopes: [ "read" ])
    backup = sqlite_backup
    @course.update!(name: "Changed since backup")
    live = Rails.root.join(ApplicationRecord.connection_db_config.database)
    staging = live.dirname.join("#{live.basename}.restore")
    assert_not staging.join("pending.json").exist?
    staged = true

    reader, writer = IO.pipe
    puma = Process.spawn(RbConfig.ruby, "-e", 'trap("INT") { exit! 0 }; STDOUT.write("."); STDOUT.flush; sleep', out: writer)
    writer.close
    assert_equal ".", reader.read(1)
    ENV["STUDYTRACK_PUMA_PID"] = puma.to_s
    callbacks = []
    assert_no_difference "Course.count" do
      post restore_settings_path, params: { file: upload(backup), confirmation: "RESTORE" },
        env: { "rack.response_finished" => callbacks }
    end
    assert_response :accepted
    assert_select "[role=status]", "Restoring — the app will restart"
    assert_equal "Changed since backup", @course.reload.name
    assert staging.join("pending.sqlite3").exist?
    assert IntegrationToken.authenticate(token)
    SQLite3::Database.open(staging.join("pending.sqlite3").to_s, readonly: true) do |staged_database|
      assert_equal 0, staged_database.get_first_value("SELECT COUNT(*) FROM integration_tokens")
    end
    assert_nil Process.waitpid(puma, Process::WNOHANG)
    callbacks.reverse_each { |callback| callback.call(request.env, response.status, response.headers, nil) }
    _, exit_status = Timeout.timeout(5) { Process.wait2(puma) }
    puma = nil
    assert_predicate exit_status, :success?

    reject_restore upload(backup), /already waiting/

    get settings_path
    assert_response :success
  ensure
    if puma
      Process.kill("KILL", puma)
      Process.waitpid(puma)
    end
    reader&.close
    writer&.close unless writer&.closed?
    ENV["STUDYTRACK_PUMA_PID"] = original_pid
    FileUtils.remove_entry(staging) if staged && staging.exist?
  end

  test "Settings displays the boot-time restore result" do
    live = Rails.root.join(ApplicationRecord.connection_db_config.database)
    staging = live.dirname.join("#{live.basename}.restore")
    FileUtils.mkdir_p(staging)
    result = staging.join("result.json")
    result.write(JSON.generate(kind: "alert", message: DatabaseRestore::FAILURE))

    get settings_path
    assert_response :success
    assert_select "[role=alert]", text: DatabaseRestore::FAILURE
  ensure
    result&.delete if result&.exist?
  end

  test "settings and data routes redirect to setup before an owner exists" do
    Event.delete_all
    List.delete_all
    Course.delete_all
    User.delete_all

    get settings_path
    assert_redirected_to setup_path
    get export_settings_path
    assert_redirected_to setup_path
    post reset_settings_path, params: { confirmation: "RESET" }
    assert_redirected_to setup_path
  end

  private
    def reject_restore(file, message)
      assert_no_difference "Course.count" do
        post restore_settings_path, params: { file: file, confirmation: "RESTORE" }
      end
      assert_redirected_to settings_path
      assert_match message, flash[:alert]
    end

    def upload(path)
      Rack::Test::UploadedFile.new(path, "application/vnd.sqlite3")
    end

    def sqlite_backup(versions: nil, sql: nil)
      path = File.join(@tmpdir, "backup-#{SecureRandom.hex(4)}.sqlite3")
      File.binwrite(path, ApplicationRecord.connection.raw_connection.serialize)
      SQLite3::Database.new(path) do |database|
        database.execute("PRAGMA foreign_keys = OFF")
        if versions
          database.execute("DELETE FROM schema_migrations")
          versions.each { |version| database.execute("INSERT INTO schema_migrations (version) VALUES (?)", [ version ]) }
        end
        database.execute_batch(sql) if sql
      end
      path
    end
end
