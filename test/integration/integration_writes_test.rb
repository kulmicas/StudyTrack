require "test_helper"

# The integration API lets a personal agent do what the owner does with courses, deadlines,
# coursework and preferences. Every write is audited as client:<token name>.
class IntegrationWritesTest < ActionDispatch::IntegrationTest
  OPENAPI = Rails.root.join("docs/integrations/studytrack-client/references/openapi.yaml")

  setup do
    travel_to Time.utc(2026, 12, 2, 12)
    User.create!(id: 1, timezone: "Europe/Helsinki", rollover_hour: 5)
    @muse = token_headers("muse", IntegrationToken::SCOPES)
  end

  test "courses are created, edited, archived and unarchived" do
    write :post, "/api/v1/courses", { name: "Statistics", brief_md: "Weekly problem sets, final exam." }
    assert_response :created
    course = Course.find(response.parsed_body.dig("course", "id"))
    assert_schema "CourseWriteResult", response.parsed_body
    assert_schema "Course", response.parsed_body.fetch("course")
    assert_match(/\A#\h{6}\z/, course.color)
    assert_equal [ "Loose" ], course.lists.pluck(:name)
    assert_equal "client:muse", Event.where(entity_type: "Course", entity_id: course.id).sole.actor

    write :patch, "/api/v1/courses/#{course.id}", { name: "Stats", expected_event_id: 0 }
    assert_response :conflict
    assert_equal "conflict", response.parsed_body.dig("error", "code")

    write :patch, "/api/v1/courses/#{course.id}", { name: "Stats", color: "#ABCDEF", expected_event_id: cursor }
    assert_response :ok
    assert_equal [ "Stats", "#ABCDEF" ], course.reload.values_at(:name, :color)

    write :patch, "/api/v1/courses/#{course.id}", { weekly_minutes: 180, expected_event_id: cursor }
    assert_response :ok
    assert_schema "CourseWriteResult", response.parsed_body
    get "/api/v1/agent/context", headers: @muse
    assert_schema "AgentContext", response.parsed_body
    target = response.parsed_body.fetch("courses").find { |row| row["id"] == course.id }.fetch("weekly_target")
    assert_equal [ 180, 0, 180 ], target.values_at("minutes", "recorded_minutes", "left_minutes")
    get "/api/v1/agent/context.md", headers: @muse
    assert_match(/Stats.*this week: 0 min of the 3 h target/, response.body)
    write :patch, "/api/v1/courses/#{course.id}", { weekly_minutes: 0, expected_event_id: cursor }
    assert_response :unprocessable_entity
    write :patch, "/api/v1/courses/#{course.id}", { weekly_minutes: nil, expected_event_id: cursor }
    assert_nil course.reload.weekly_minutes

    running = Ops::StartTimer.call(actor: "owner", course_id: course.id)
    write :patch, "/api/v1/courses/#{course.id}", { archived: true, expected_event_id: cursor }
    assert_response :unprocessable_entity
    assert_match(/Stop the course timer/, response.parsed_body.dig("error", "message"))
    travel 10.minutes
    Ops::StopTimer.call(actor: "owner", session_id: running.id)

    write :patch, "/api/v1/courses/#{course.id}", { archived: true, expected_event_id: cursor }
    assert_response :ok
    assert response.parsed_body.dig("course", "archived")
    assert course.reload.archived_at

    write :patch, "/api/v1/courses/#{course.id}", { archived: false, expected_event_id: cursor }
    assert_response :ok
    assert_nil course.reload.archived_at

    write :post, "/api/v1/courses", { name: 42 }
    assert_response :bad_request
    assert_equal "name must be a string.", response.parsed_body.dig("error", "message")
    write :post, "/api/v1/courses", { name: "X", passed: true }
    assert_response :created, "unknown fields are ignored"
  end

  test "deadlines are added, deduplicated, edited, dropped and deleted" do
    course = Course.create!(name: "Economics", color: "#123456")
    write :post, "/api/v1/commitments", { course_id: course.id, title: "Problem set 3", due_on: "2026-12-10",
      due_time: "16:00", kind: "submission" }
    assert_response :created
    assert_schema "CommitmentWriteResult", response.parsed_body
    assert_schema "Commitment", response.parsed_body.fetch("commitment")
    commitment = Commitment.find(response.parsed_body.dig("commitment", "id"))
    assert_equal [ "Problem set 3", Date.new(2026, 12, 10), "16:00", "submission" ],
      commitment.values_at(:title, :due_on, :due_time, :kind)

    assert_no_difference "Commitment.count" do
      write :post, "/api/v1/commitments", { course_id: course.id, title: " problem  SET 3", due_on: "2026-12-10" }
    end
    assert_response :conflict
    assert_equal "duplicate", response.parsed_body.dig("error", "code")
    assert_equal commitment.id, response.parsed_body.dig("error", "commitment_id")

    write :post, "/api/v1/commitments", { course_id: course.id, title: "Problem set 4", due_on: "12/17/2026" }
    assert_response :bad_request
    write :post, "/api/v1/commitments", { course_id: course.id, title: "Problem set 4" }
    assert_response :bad_request
    assert_equal "Missing due_on.", response.parsed_body.dig("error", "message")

    write :patch, "/api/v1/commitments/#{commitment.id}", { due_on: "2026-12-12", note: "Extended", expected_event_id: cursor }
    assert_response :ok
    assert_equal [ Date.new(2026, 12, 12), "Extended", "Problem set 3" ], commitment.reload.values_at(:due_on, :note, :title)

    write :put, "/api/v1/commitments/#{commitment.id}/outcome", { outcome: "dropped", expected_event_id: cursor }
    assert_response :ok
    assert_equal "dropped", commitment.reload.outcome

    item_list = course.lists.create!(name: "Sets", position: 1)
    item_list.items.create!(label: "PS 3", commitment:, source: "owner", source_ref: "PS 3")
    write :delete, "/api/v1/commitments/#{commitment.id}", { expected_event_id: cursor }
    assert_response :unprocessable_entity
    assert_match(/Unlink it before deleting/, response.parsed_body.dig("error", "message"))

    item_list.items.update_all(commitment_id: nil)
    write :delete, "/api/v1/commitments/#{commitment.id}", { expected_event_id: cursor }
    assert_response :ok
    assert_schema "DeletedResult", response.parsed_body
    assert_equal({ "type" => "commitment", "id" => commitment.id }, response.parsed_body.fetch("deleted"))
    assert_not Commitment.exists?(commitment.id)
    deletion = Event.where(entity_type: "Commitment", entity_id: commitment.id).order(:id).last
    assert_equal [ "client:muse", nil ], [ deletion.actor, deletion.after ]
    assert_equal "Problem set 3", deletion.before.fetch("title")
  end

  test "coursework lists are created, read, merged by label, ticked in bulk and archived" do
    course = Course.create!(name: "History", color: "#123456")
    write :post, "/api/v1/lists", { course_id: course.id, name: "Readings", done_means: "read and noted",
      items: [ { label: "Ch 1", title: "Origins" }, { label: "Ch 2" }, { label: "Ch 3", due_on: "2026-12-05" } ] }
    assert_response :created
    assert_schema "ListWriteResult", response.parsed_body
    list = List.find(response.parsed_body.dig("list", "id"))
    assert_equal %w[Ch\ 1 Ch\ 2 Ch\ 3], response.parsed_body.dig("list", "items").map { |item| item.fetch("label") }
    response.parsed_body.dig("list", "items").each { |item| assert_schema "ListItem", item }
    assert_equal %w[owner], list.items.distinct.pluck(:source)

    get "/api/v1/agent/context", headers: @muse
    row = response.parsed_body.dig("items", "lists").find { |entry| entry.fetch("id") == list.id }
    assert_equal({ "id" => list.id, "course_id" => course.id, "name" => "Readings", "done_means" => "read and noted",
      "target_on" => nil, "open_items" => 3, "done_items" => 0 }, row)
    get "/api/v1/agent/context.md", headers: @muse
    assert_includes response.body, "[list #{list.id}] course #{course.id} · Readings: 3 open, 0 done"

    get "/api/v1/lists/#{list.id}", headers: token_headers("reader", [ "read" ])
    assert_response :ok
    assert_schema "ListReadResult", response.parsed_body
    assert_equal "Origins", response.parsed_body.dig("list", "items", 0, "title")

    write :patch, "/api/v1/lists/#{list.id}", { target_on: "2026-12-20", expected_event_id: cursor,
      items: [ { label: "Ch 2", title: "Empires" }, { label: "Ch 4" } ] }
    assert_response :ok
    assert_equal [ [ "Ch 1", "Origins" ], [ "Ch 2", "Empires" ], [ "Ch 3", nil ], [ "Ch 4", nil ] ],
      list.items.order(:position).pluck(:label, :title)
    assert_equal Date.new(2026, 12, 20), list.reload.target_on

    write :patch, "/api/v1/lists/#{list.id}", { items: [ { label: "Ch 5", pages: 30 } ], expected_event_id: cursor }
    assert_response :bad_request
    assert_match(/unknown fields: pages/, response.parsed_body.dig("error", "message"))

    write :put, "/api/v1/lists/#{list.id}/completion", { labels: [ "Ch 1", "Ch 2" ], done_on: "2026-12-01", expected_event_id: cursor }
    assert_response :ok
    assert_schema "ItemsWriteResult", response.parsed_body
    assert_equal [ "2026-12-01" ] * 2, response.parsed_body.fetch("items").map { |item| item.fetch("done_on") }
    assert_equal %w[Ch\ 1 Ch\ 2], list.items.where.not(done_on: nil).order(:position).pluck(:label)

    write :put, "/api/v1/lists/#{list.id}/completion", { labels: [ "Ch 9" ], done_on: "2026-12-01", expected_event_id: cursor }
    assert_response :unprocessable_entity
    write :put, "/api/v1/lists/#{list.id}/completion", { labels: [], done_on: nil, expected_event_id: cursor }
    assert_response :bad_request

    ch4 = list.items.find_by!(label: "Ch 4")
    write :delete, "/api/v1/items/#{ch4.id}", { expected_event_id: cursor }
    assert_response :ok
    assert_equal({ "type" => "item", "id" => ch4.id }, response.parsed_body.fetch("archived"))
    assert ch4.reload.archived_at
    write :delete, "/api/v1/items/#{ch4.id}", { expected_event_id: cursor }
    assert_response :unprocessable_entity

    write :delete, "/api/v1/lists/#{list.id}", { expected_event_id: cursor }
    assert_response :ok
    assert list.reload.archived_at
    assert_equal [ [ "Ch 1", false ], [ "Ch 2", false ], [ "Ch 3", true ], [ "Ch 4", true ] ],
      list.items.order(:position).map { |item| [ item.label, item.archived_at.present? ] }
    get "/api/v1/agent/context", headers: @muse
    assert_not_includes response.parsed_body.dig("items", "lists").map { |entry| entry.fetch("id") }, list.id
    assert_equal [ "client:muse" ], Event.where(entity_type: %w[List Item]).distinct.pluck(:actor)
  end

  test "standing preferences are saved, reworded and removed" do
    write :post, "/api/v1/preferences", { label: "No studying on Sundays" }
    assert_response :created
    assert_schema "PreferenceWriteResult", response.parsed_body
    preference = StudyPreference.find(response.parsed_body.dig("preference", "id"))

    write :patch, "/api/v1/preferences/#{preference.id}", { label: "No studying on Sundays before noon", expected_event_id: cursor }
    assert_response :ok
    assert_equal "No studying on Sundays before noon", preference.reload.label

    write :delete, "/api/v1/preferences/#{preference.id}", { expected_event_id: cursor }
    assert_response :ok
    assert_schema "RemovedResult", response.parsed_body
    assert_empty StudyPreference.active
    assert_equal [ "client:muse" ], Event.where(entity_type: "StudyPreference").distinct.pluck(:actor)
  end

  test "each write needs its scope and an Idempotency-Key, and a retry replays without writing again" do
    reader = token_headers("reader", [ "read", "commitment:write" ])
    write :post, "/api/v1/courses", { name: "Physics" }, headers: reader
    assert_response :forbidden
    assert_equal "This request requires the coursework:write scope.", response.parsed_body.dig("error", "message")
    write :post, "/api/v1/preferences", { label: "Mornings" }, headers: reader
    assert_response :forbidden
    get "/api/v1/lists/1", headers: token_headers("ticker", [ "coursework:write" ])
    assert_response :forbidden

    post "/api/v1/courses", params: { name: "Physics" }, headers: @muse, as: :json
    assert_response :bad_request

    headers = @muse.merge("Idempotency-Key" => "add-physics-0001")
    assert_difference -> { Course.count } => 1, -> { Event.count } => 2 do
      2.times { post "/api/v1/courses", params: { name: "Physics" }, headers:, as: :json }
    end
    assert_response :created
    assert_equal "true", response.headers["Idempotent-Replayed"]

    post "/api/v1/courses", params: { name: "Chemistry" }, headers:, as: :json
    assert_response :unprocessable_entity
    assert_equal "idempotency_key_reused", response.parsed_body.dig("error", "code")

    write :patch, "/api/v1/commitments/999999", { title: "Nope", expected_event_id: cursor }
    assert_response :not_found
  end

  test "the instance serves its own agent guide and OpenAPI contract to any valid token" do
    get "/api/v1/agent/guide.md"
    assert_response :unauthorized

    timer_only = token_headers("stopwatch", [ "timer" ])
    get "/api/v1/agent/guide.md", headers: timer_only
    assert_response :ok
    assert_equal "text/markdown", response.media_type
    assert_includes response.body, "# StudyTrack for your Muse"
    assert_includes response.body, "](/api/v1/openapi.yaml)"
    assert_not_includes response.body, "](../studytrack-client/references/openapi.yaml)"

    get "/api/v1/openapi.yaml", headers: timer_only
    assert_response :ok
    assert_equal "application/yaml", response.media_type
    assert_equal openapi, YAML.safe_load(response.body, aliases: true)
  end

  private
    def write(method, path, body, headers: @muse)
      @key_sequence = (@key_sequence || 0) + 1
      send(method, path, params: body, headers: headers.merge("Idempotency-Key" => "test-write-#{@key_sequence.to_s.rjust(4, '0')}"),
        as: :json)
    end

    def cursor = Event.maximum(:id) || 0

    def token_headers(name, scopes)
      { "Authorization" => "Bearer #{Ops::CreateIntegrationToken.call(actor: "owner", name:, scopes:)}" }
    end

    def openapi
      @openapi ||= YAML.safe_load_file(OPENAPI, aliases: true)
    end

    def assert_schema(name, object)
      schema = openapi.dig("components", "schemas", name)
      assert schema, "OpenAPI has no #{name} schema"
      assert_empty schema.fetch("required") - object.keys, "#{name} is missing required fields"
      assert_empty object.keys - schema.fetch("properties").keys, "#{name} has undocumented fields"
    end
end
