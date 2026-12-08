require "test_helper"

class IntegrationApiTest < ActionDispatch::IntegrationTest
  include ActiveSupport::Testing::ConstantStubbing

  OPENAPI = Rails.root.join("docs/integrations/studytrack-client/references/openapi.yaml")

  setup do
    User.create!(id: 1, timezone: "Europe/Helsinki", rollover_hour: 5)
    @course = Course.create!(name: "Calculus", color: "#123456")
    @read_headers = token_headers("widget", [ "read" ])
    @timer_headers = token_headers("stopwatch", [ "timer" ])
  end

  test "requires a valid scoped bearer token and rejects tokens passed in query strings" do
    get "/api/v1/state", params: { token: @read_headers.fetch("Authorization").delete_prefix("Bearer ") }
    assert_response :unauthorized
    assert_equal "Bearer", response.headers["WWW-Authenticate"]
    assert_equal "unauthorized", response.parsed_body.dig("error", "code")

    get "/api/v1/state", headers: @timer_headers
    assert_response :forbidden
    assert_equal "insufficient_scope", response.parsed_body.dig("error", "code")

    Ops::RevokeIntegrationToken.call(actor: "owner", id: IntegrationToken.find_by!(name: "widget").id)
    get "/api/v1/state", headers: @read_headers
    assert_response :unauthorized
  end

  test "OpenAPI documents every version one route and method" do
    expected = openapi.fetch("paths").flat_map do |path, operations|
      operations.keys.map { |method| [ method.upcase, path ] }
    end
    actual = Rails.application.routes.routes.filter_map do |route|
      path = route.path.spec.to_s.delete_suffix("(.:format)")
      next unless path.start_with?("/api/v1/")

      [ route.verb, path.gsub(/:(\w+)/, '{\1}') ]
    end

    assert_equal actual.sort, expected.sort
  end

  test "state uses the owner's rollover and clips and sums intervals before rounding" do
    rollover = Time.utc(2026, 12, 2, 3)
    date = rollover.to_date
    Allocation.create!(course: @course, study_date: date, minutes: 45)
    StudySession.create!(course: @course, source: :manual, started_at: rollover - 50, ended_at: rollover + 25)
    StudySession.create!(course: @course, source: :manual, started_at: rollover + 50, ended_at: rollover + 75)
    running = travel_to(rollover + 100) { Ops::StartTimer.call(actor: "owner", course_id: @course.id) }

    travel_to(rollover + 125) { get "/api/v1/state", headers: @read_headers }
    assert_response :ok
    state = response.parsed_body
    assert_schema_fields "StudyState", state
    assert_equal (rollover + 125).iso8601(6), state.fetch("server_now")
    assert_equal date.iso8601, state.fetch("study_date")
    assert_equal "provisional", state.fetch("day_state")
    assert_equal (rollover + 1.day).iso8601, state.fetch("rollover_at")
    assert_equal [ { "id" => @course.id, "name" => "Calculus", "color" => CoursePalette.new.color(@course), "archived" => false,
      "planned_minutes" => 45, "recorded_minutes" => 1, "recorded_seconds" => 75 } ], state.fetch("courses")
    assert_schema_fields "CourseState", state.fetch("courses").sole
    assert_schema_fields "RunningTimer", state.fetch("running_timer")
    assert_equal({ "id" => running.id, "course_id" => @course.id, "started_at" => running.started_at.utc.iso8601(6) },
      state.fetch("running_timer"))
    assert_equal Event.maximum(:id), state.fetch("event_id")
  end

  test "state reports the palette colour Today shows and marks archived courses" do
    Course.create!(name: "Biology", color: CoursePalette::SLOTS.fetch(5))
    archived = Course.create!(name: "Old seminar", color: "#000000", archived_at: Time.current)
    StudySession.create!(course: archived, source: :manual, started_at: 2.minutes.ago, ended_at: 1.minute.ago)

    get "/api/v1/state", headers: @read_headers
    assert_response :ok
    courses = response.parsed_body.fetch("courses").index_by { |course| course.fetch("name") }
    palette = CoursePalette.new
    assert_equal palette.color(@course), courses.fetch("Calculus").fetch("color")
    assert_equal CoursePalette::SLOTS.fetch(5), courses.fetch("Biology").fetch("color")
    assert_equal palette.color(archived), courses.fetch("Old seminar").fetch("color")
    assert_equal [ false, false, true ], courses.values_at("Calculus", "Biology", "Old seminar").map { |course| course.fetch("archived") }
    refute_equal courses.fetch("Calculus").fetch("color"), courses.fetch("Biology").fetch("color")
  end

  test "timer mutations are audited as the token name and use server time" do
    time = Time.utc(2026, 12, 2, 12)
    post "/api/v1/timer/start", params: { course_id: @course.id }, headers: @read_headers, as: :json
    assert_response :forbidden

    post "/api/v1/timer/start?course_id=#{@course.id}", params: {}, headers: @timer_headers, as: :json
    assert_response :bad_request

    post "/api/v1/timer/start", params: +"{", headers: @timer_headers.merge("Content-Type" => "application/json")
    assert_response :bad_request
    assert_equal "invalid_request", response.parsed_body.dig("error", "code")

    travel_to(time) do
      post "/api/v1/timer/start", params: { course_id: @course.id, actor: "owner", started_at: "ignored" },
        headers: @timer_headers, as: :json
      assert_response :created
      assert_schema_fields "Timer", response.parsed_body
      assert_equal time.iso8601(6), response.parsed_body.fetch("started_at")
      assert_nil response.parsed_body.fetch("ended_at")
    end
    session_id = response.parsed_body.fetch("id")
    assert_equal "client:stopwatch", Event.order(:id).last.actor

    travel_to(time + 1.minute) do
      assert_no_difference "Event.count" do
        post "/api/v1/timer/start", params: { course_id: @course.id }, headers: @timer_headers, as: :json
        assert_response 422
      end

      post "/api/v1/timer/stop", params: { session_id:, ended_at: "ignored" }, headers: @timer_headers, as: :json
      assert_response :ok
      assert_equal Time.current.utc.iso8601(6), response.parsed_body.fetch("ended_at")
      assert_equal "client:stopwatch", Event.order(:id).last.actor
    end
  end

  test "a timer write with an Idempotency-Key replays on retry instead of failing" do
    start = -> { post "/api/v1/timer/start", params: { course_id: @course.id }, headers: @timer_headers.merge("Idempotency-Key" => "bar-start-1"), as: :json }
    start.call
    assert_response :created
    first = response.parsed_body
    assert_no_difference -> { Event.count } do
      start.call
      assert_response :created
      assert_equal "true", response.headers["Idempotent-Replayed"]
      assert_equal first, response.parsed_body
    end

    stop = -> { post "/api/v1/timer/stop", params: { session_id: first.fetch("id") }, headers: @timer_headers.merge("Idempotency-Key" => "bar-stop-1"), as: :json }
    stop.call
    assert_response :ok
    assert_no_difference -> { Event.count } do
      stop.call
      assert_response :ok
      assert_equal "true", response.headers["Idempotent-Replayed"]
    end

    post "/api/v1/timer/stop", params: { session_id: first.fetch("id") }, headers: @timer_headers.merge("Idempotency-Key" => "bar"), as: :json
    assert_response :bad_request
  end

  test "events validate resume cursors" do
    get "/api/v1/events", headers: @read_headers.merge("Last-Event-ID" => "not-a-cursor")
    assert_response :bad_request
    assert_equal "invalid_request", response.parsed_body.dig("error", "code")
  end

  test "events replay bounded audit metadata and reset a cursor ahead of the server" do
    cursor = Event.maximum(:id)
    event = Event.create!(actor: "owner", op: "save_context_feed", entity_type: "ExternalContextFeed",
      entity_id: 1, after: { content: "private context" })

    stub_const(Api::V1::EventsController, :STREAM_DURATION, 0) do
      get "/api/v1/events", headers: @read_headers.merge("Last-Event-ID" => cursor.to_s)
      assert_response :ok
      assert_equal "text/event-stream", response.media_type
      assert_includes response.body, "event: change"
      assert_includes response.body, "id: #{event.id}"
      refute_includes response.body, "private context"
      assert_schema_fields "ChangeEvent", event_payload
      assert_equal event.id, event_payload.fetch("id")

      get "/api/v1/events", headers: @read_headers.merge("Last-Event-ID" => (event.id + 1).to_s)
      assert_response :ok
      assert_includes response.body, "event: reset"
      assert_includes response.body, "id: #{event.id}"
      assert_schema_fields "ResetEvent", event_payload

      Event.insert_all!(Array.new(Api::V1::EventsController::MAX_REPLAY) do
        { actor: "owner", op: "save_context_feed", entity_type: "ExternalContextFeed", entity_id: 1 }
      end)
      get "/api/v1/events", headers: @read_headers.merge("Last-Event-ID" => cursor.to_s)
      assert_response :ok
      assert_includes response.body, "event: reset"
      assert_includes response.body, "id: #{Event.maximum(:id)}"
      refute_includes response.body, "event: change"
    end
  end

  test "each token gets its own event stream, and two tokens can stream at once" do
    streams = Api::V1::EventsController::STREAMS
    widget = IntegrationToken.find_by!(name: "widget").id
    muse_headers = token_headers("muse", [ "read" ])
    streams.add(widget)

    get "/api/v1/events", headers: @read_headers
    assert_response :service_unavailable
    assert_equal "2", response.headers["Retry-After"]
    assert_equal "stream_busy", response.parsed_body.dig("error", "code")
    assert_match "already has an open event stream", response.parsed_body.dig("error", "message")

    stub_const(Api::V1::EventsController, :STREAM_DURATION, 0) do
      get "/api/v1/events", headers: muse_headers
      assert_response :ok
    end
    assert_equal Set[widget], streams

    streams.add(0)
    get "/api/v1/events", headers: muse_headers
    assert_response :service_unavailable
    assert_equal "The event stream is busy.", response.parsed_body.dig("error", "message")
  ensure
    streams.clear
  end

  private
    def openapi
      @openapi ||= YAML.safe_load_file(OPENAPI)
    end

    def assert_schema_fields(schema_name, object)
      schemas = openapi.fetch("components").fetch("schemas")
      schema = schemas.fetch(schema_name)
      required = if schema.key?("allOf")
        schema.fetch("allOf").flat_map do |part|
          part.fetch("required") { schemas.fetch(part.fetch("$ref").split("/").last).fetch("required") }
        end
      else
        schema.fetch("required")
      end

      assert_equal required.sort, object.keys.sort
    end

    def event_payload
      JSON.parse(response.body.lines.grep(/^data: /).sole.delete_prefix("data: "))
    end

    def token_headers(name, scopes)
      raw = Ops::CreateIntegrationToken.call(actor: "owner", name:, scopes:)
      { "Authorization" => "Bearer #{raw}" }
    end
end
