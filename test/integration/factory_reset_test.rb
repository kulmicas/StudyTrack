require "test_helper"

class FactoryResetTest < ActionDispatch::IntegrationTest
  self.use_transactional_tests = false

  setup do
    @database = Rails.root.join(ApplicationRecord.connection_db_config.database).expand_path
    @glob = "#{@database.basename.to_s.delete_suffix(".sqlite3")}.before-reset-*.sqlite3"
    @before = @database.dirname.glob(@glob)
    Ops::SetupOwner.call(actor: "owner",
      owner_attributes: { timezone: "Europe/Helsinki", rollover_hour: 5 },
      courses: [ { name: "Linear Algebra", color: "#4664d9" } ])
  end

  teardown do
    (@database.dirname.glob(@glob) - @before).each(&:delete)
    Ops::FactoryReset::MODELS.each(&:delete_all)
  end

  test "factory reset requires RESET confirmation before erasing anything" do
    assert_no_difference [ "User.count", "Course.count", "Event.count" ] do
      post reset_settings_path, params: { confirmation: "reset" }
    end
    assert_redirected_to settings_path
    assert_match(/Type RESET/, flash[:alert])
    assert_empty(@database.dirname.glob(@glob) - @before)
  end

  test "factory reset saves a valid safety snapshot, erases all data, and opens setup" do
    token = Ops::CreateIntegrationToken.call(actor: "owner", name: "widget", scopes: [ "read" ])
    post reset_settings_path, params: { confirmation: "RESET" }
    assert_redirected_to setup_path
    follow_redirect!
    assert_response :success
    assert_select "h1", "Set up StudyTrack"
    assert_select '[role="status"]', /StudyTrack has been reset/

    assert_not User.exists?
    assert_not Course.exists?
    assert_not List.exists?
    assert_not Event.exists?
    assert_nil IntegrationToken.authenticate(token)

    snapshots = @database.dirname.glob(@glob) - @before
    assert_equal 1, snapshots.size
    SQLite3::Database.new(snapshots.sole.to_s, readonly: true) do |snapshot|
      assert_equal "ok", snapshot.get_first_value("PRAGMA integrity_check")
      assert_equal "Linear Algebra", snapshot.get_first_value("SELECT name FROM courses")
    end
  end
end
