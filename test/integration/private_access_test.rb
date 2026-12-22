require "test_helper"

# How StudyTrack is reached: plain HTTP on localhost, or HTTPS through `tailscale serve`.
class PrivateAccessTest < ActionDispatch::IntegrationTest
  TAILNET = "machine.tail1234.ts.net"

  setup do
    User.create!(id: 1, timezone: "Etc/UTC", rollover_hour: 4)
    @course = Ops::UpsertCourse.call(actor: "owner", name: "Biology")
    @forgery_protection = ActionController::Base.allow_forgery_protection
    ActionController::Base.allow_forgery_protection = true
  end

  teardown { ActionController::Base.allow_forgery_protection = @forgery_protection }

  test "forms work over plain HTTP on localhost" do
    host! "localhost:3000"
    start_timer(origin: "http://localhost:3000")

    assert_response :redirect
    assert_equal 1, StudySession.running.count
    assert_no_match(/secure/i, @session_cookie)
    assert_nil response.headers["strict-transport-security"]
  end

  test "forms work through tailscale serve, with secure cookies" do
    host! TAILNET
    proxy = { "X-Forwarded-Proto" => "https", "X-Forwarded-Host" => TAILNET }
    start_timer(origin: "https://#{TAILNET}", headers: proxy)

    assert_response :redirect
    assert_equal 1, StudySession.running.count
    assert_match(/;\s*secure/i, @session_cookie)
    assert response.headers["strict-transport-security"]
  end

  test "a form sent from another website is refused" do
    host! "localhost:3000"
    start_timer(origin: "http://attacker.example")

    assert_response :unprocessable_content
    assert_equal 0, StudySession.count
  end

  test "private addresses are answered" do
    [ "localhost", "localhost:3000", "127.0.0.1:3000", "192.168.1.20:3000", "[::1]:3000", TAILNET ].each do |name|
      get root_path, env: { "HTTP_HOST" => name }
      assert_response :success, name
    end
  end

  test "any other hostname is refused, whichever header carries it" do
    [ "attacker.example", "ts.net.attacker.example", "localhost.attacker.example", "evil-ts.net" ].each do |name|
      host! name
      get backup_path
      assert_response :forbidden, name
    end

    host! "localhost:3000"
    get backup_path, headers: { "X-Forwarded-Host" => "attacker.example" }
    assert_response :forbidden
  end

  private
    def start_timer(origin:, headers: {})
      get root_path, headers: headers
      assert_response :success
      token = css_select("meta[name=csrf-token]").first["content"]
      @session_cookie = Array(response.headers["set-cookie"]).join("\n")
      # The browser sees the proxy's HTTPS address, so it returns secure cookies. The test client doesn't.
      headers = headers.merge("Cookie" => @session_cookie[/\A[^;]+/])
      post timers_path, params: { course_id: @course.id, authenticity_token: token },
        headers: headers.merge("Origin" => origin)
    end
end
