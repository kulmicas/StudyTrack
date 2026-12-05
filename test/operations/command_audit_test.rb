require "test_helper"

class CommandAuditTest < ActiveSupport::TestCase
  class UpdateUser < Ops::Command
    def call(user:, attributes:)
      transaction do
        user.assign_attributes(attributes)
        save(user)
      end
    end
  end

  setup do
    @user = User.create!(id: 1, timezone: "Etc/UTC", rollover_hour: 5,
      ai_provider: "openai", ai_model: "old-model", ai_api_key: "sk-old-key")
  end

  test "the audit trail omits encrypted attributes, digests, keys, and secrets" do
    UpdateUser.call(actor: "owner", user: @user, attributes: {
      timezone: "Europe/Helsinki", ai_model: "new-model", ai_api_key: "sk-new-key"
    })

    event = Event.find_by!(entity_type: "User")
    assert_equal "Europe/Helsinki", event.after["timezone"]
    assert_equal "Etc/UTC", event.before["timezone"]

    audited = [ event.before, event.after ].to_json
    assert_not_includes audited, "sk-old-key"
    assert_not_includes audited, "sk-new-key"
    assert_not_includes audited, "ai_api_key"
    assert_not_includes audited, "ai_model"
    assert_not_includes audited, "openai"
  end

  test "a change limited to credentials writes no audit record" do
    assert_no_difference "Event.count" do
      UpdateUser.call(actor: "owner", user: @user, attributes: { ai_api_key: "sk-rotated" })
    end
  end
end
