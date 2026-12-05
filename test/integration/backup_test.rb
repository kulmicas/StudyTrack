require "test_helper"

class BackupTest < ActionDispatch::IntegrationTest
  self.use_transactional_tests = false

  test "the owner downloads a valid snapshot of the committed primary database" do
    owner = Ops::SetupOwner.call(actor: "owner",
      owner_attributes: { timezone: "Etc/UTC" },
      courses: [ { name: "Math", color: "#638278" } ])

    get backup_path
    assert_response :success
    assert_equal "application/vnd.sqlite3", response.media_type
    assert_match(/attachment;.*\.sqlite3/, response.headers.fetch("Content-Disposition"))
    assert_match(/no-store/, response.headers.fetch("Cache-Control"))

    Dir.mktmpdir do |directory|
      path = File.join(directory, "snapshot.sqlite3")
      File.binwrite(path, response.body)
      SQLite3::Database.new(path, readonly: true) do |snapshot|
        assert_equal "ok", snapshot.get_first_value("PRAGMA integrity_check")
        assert_equal "Math", snapshot.get_first_value("SELECT name FROM courses")
        assert_equal 3, snapshot.get_first_value("SELECT count(*) FROM events")
      end
    end
  ensure
    if owner
      Event.delete_all
      ApplicationRecord.connection.disable_referential_integrity do
        List.where(course_id: Course.where(name: "Math").select(:id)).delete_all
        Course.where(name: "Math").delete_all
      end
      owner.destroy!
    end
  end
end
