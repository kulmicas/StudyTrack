require "test_helper"

class ApplicationCable::ConnectionTest < ActionCable::Connection::TestCase
  test "the sole owner can subscribe once setup has completed" do
    owner = User.create!(id: 1, timezone: "Etc/UTC")

    connect
    assert_equal owner, connection.current_user
  end

  test "connections before setup are rejected" do
    assert_reject_connection { connect }
  end
end
