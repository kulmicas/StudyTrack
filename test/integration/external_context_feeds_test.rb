require "test_helper"

class ExternalContextFeedsTest < ActionDispatch::IntegrationTest
  setup do
    User.create!(id: 1, timezone: "Europe/Helsinki")
    @token = Ops::CreateIntegrationToken.call(actor: "owner", name: "lms", scopes: [ "context:write" ])
  end

  test "a context client can refresh its feed and the owner can inspect it" do
    freeze_time do
      original = "Read chapter 2"
      push("math", content: original)
      assert_response :ok
      assert_equal({ "name" => "math", "content" => original, "expires_at" => 60.seconds.from_now.iso8601(6) }, response.parsed_body)
      feed = ExternalContextFeed.sole
      assert_equal "client:lms", feed.actor

      push("math", content: "<script>alert(1)</script>", ttl_seconds: 300)
      assert_response :ok
      assert_equal feed, ExternalContextFeed.sole
      event = Event.where(entity_type: "ExternalContextFeed").last
      assert_equal feed.id, event.entity_id
      assert_equal "client:lms", event.actor
      assert_equal Digest::SHA256.hexdigest(original), event.before.fetch("content_sha256")
      refute event.before.key?("content")
      assert_equal Digest::SHA256.hexdigest("<script>alert(1)</script>"), event.after.fetch("content_sha256")
      refute event.after.key?("content")

      get settings_path
      assert_response :ok
      assert_select "section[aria-labelledby='settings-context-feeds-title']" do
        assert_select "summary", /math.*lms/m
        assert_select "time[datetime]", count: 1
        assert_select "p", "<script>alert(1)</script>"
        assert_select "script", count: 0
      end
    end
  end

  test "only the context-write scope can push feeds" do
    token = Ops::CreateIntegrationToken.call(actor: "owner", name: "readonly", scopes: [ "read" ])
    assert_no_difference "ExternalContextFeed.count" do
      push("math", token: nil)
      assert_response :unauthorized
      push("math", token:)
      assert_response :forbidden
    end
  end

  test "refreshes are scoped to the client and expired feeds free space" do
    freeze_time do
      other = Ops::CreateIntegrationToken.call(actor: "owner", name: "another-lms", scopes: [ "context:write" ])
      push("math", token: other, content: "Another feed", ttl_seconds: 120)
      push("math", content: "Chapter 2")
      6.times { |index| push("course-#{index}", ttl_seconds: 120) }
      assert_equal 8, ExternalContextFeed.active.count
      assert_equal 2, ExternalContextFeed.where(name: "math").count

      push("math", content: "Chapter 3")
      assert_response :ok
      assert_no_difference [ "ExternalContextFeed.count", "Event.count" ] do
        push("ninth")
        assert_response 422
      end

      travel 60.seconds
      assert_equal 7, ExternalContextFeed.active.count
      push("ninth")
      assert_response :ok
      assert_equal 8, ExternalContextFeed.count
      assert_equal "Another feed", ExternalContextFeed.find_by!(name: "math").content
    end
  end

  test "validates the name, UTF-8 byte limit and integer lifetime before storing a feed" do
    assert_no_difference [ "ExternalContextFeed.count", "Event.count" ] do
      push("Math_Details")
      assert_response 422
      push("math.json")
      assert_response 404
      push("math", content: "ä" * 1_025)
      assert_response 422
      push("math", content: "   ")
      assert_response 422
      push("math", content: [ "Chapter 2" ])
      assert_response 422
      push("math", ttl_seconds: "60")
      assert_response 422
      push("math", ttl_seconds: 59)
      assert_response 422
      push("math", ttl_seconds: 604_801)
      assert_response 422
    end

    push("math", content: "ä" * 1_024, ttl_seconds: 604_800)
    assert_response :ok
  end

  private
    def push(name, content: "Study details", ttl_seconds: 60, token: @token)
      headers = token ? { "Authorization" => "Bearer #{token}" } : {}
      put "/api/v1/context_feeds/#{name}", params: { content:, ttl_seconds: }, headers:, as: :json
    end
end
