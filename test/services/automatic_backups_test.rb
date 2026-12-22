require "test_helper"

class AutomaticBackupsTest < ActionDispatch::IntegrationTest
  # VACUUM INTO can't run inside a transaction.
  self.use_transactional_tests = false

  setup do
    @backups = AutomaticBackups.new
    @directory = Rails.root.join("#{ApplicationRecord.connection_db_config.database}.backups")
    FileUtils.rm_rf(@directory)
    Ops::SetupOwner.call(actor: "owner", owner_attributes: { timezone: "Etc/UTC" },
      courses: [ { name: "Math", color: "#638278" } ])
  end

  teardown do
    FileUtils.rm_rf(@directory)
    Ops::FactoryReset::MODELS.each(&:delete_all)
  end

  test "saves one restorable copy a day and keeps the newest" do
    travel_to Time.utc(2027, 10, 1, 12)
    2.times { AutomaticBackupJob.perform_now }
    assert_equal [ Date.new(2027, 10, 1) ], @backups.all.map(&:date)
    path = @backups.all.sole.path
    assert_equal 0o600, path.stat.mode & 0o777
    SQLite3::Database.new(path.to_s, readonly: true) do |copy|
      assert_equal "Math", copy.get_first_value("SELECT name FROM courses")
      ApplicationRecord.with_connection { |live| BackupFile.validate!(copy, against: live.raw_connection) }
    end

    AutomaticBackups::KEEP.times { |n| travel_to(Time.utc(2027, 10, 2 + n, 12)) { AutomaticBackupJob.perform_now } }
    assert_equal AutomaticBackups::KEEP, @backups.all.size
    assert_equal Date.new(2027, 10, 2), @backups.all.last.date
    assert_empty @directory.glob(".snapshot-*")
  end

  test "Settings lists the copies and serves only those" do
    AutomaticBackupJob.perform_now
    date = @backups.all.sole.date.iso8601
    get settings_path
    assert_select "a[href=?]", automatic_backup_path(date), "Download"
    get automatic_backup_path(date)
    assert_response :success
    assert_match(/no-store/, response.headers["Cache-Control"])
    assert response.body.b.start_with?(BackupFile::HEADER)
    [ "2001-01-01", "..%2Ftest.sqlite3" ].each do |id|
      get "/automatic_backups/#{id}"
      assert_response :not_found
    end
  end

  test "nothing is saved before setup" do
    Ops::FactoryReset::MODELS.each(&:delete_all)
    AutomaticBackupJob.perform_now
    assert_empty @backups.all
  end
end
