require "test_helper"
require_relative "../support/fake_agent_provider"

class WhatNowTest < ActionDispatch::IntegrationTest
  include FakeAgentProvider

  setup do
    @owner = User.create!(id: 1, timezone: "Europe/Helsinki",
      ai_provider: "openrouter", ai_model: "deepseek/deepseek-v4-flash", ai_api_key: "fake-key")
    @course = Ops::UpsertCourse.call(actor: "owner", name: "Linear Algebra", color: "#3b5bdb")
    @date = StudyDay.new(@owner).date_at
    Ops::ReplanDay.call(
      actor: "owner",
      study_date: @date,
      operation_id: SecureRandom.uuid,
      expected_revision: 0,
      entries: [ { course_id: @course.id, minutes: 45, nudge: "PS4 setup sheet" } ],
      decision: "agree"
    )
  end

  test "returns an ephemeral read-only suggestion with no tools, zero SQL writes, and untrusted_data boundaries" do
    @owner.update!(ai_replan_model: "z-ai/glm-5.3")
    Ops::UpsertExternalContextFeed.call(actor: "client:lms", name: "algebra", content: "Chapter 2 is available", ttl_seconds: 300)
    captured_payload = nil
    suggestion = "You have 25 minutes. Start the PS4 setup sheet for Linear Algebra."

    handler = ->(payload, _headers) {
      captured_payload = payload
      [ 200, { id: "wn-1", choices: [ { message: { role: "assistant", content: suggestion }, finish_reason: "stop" } ] } ]
    }

    writes = []
    subscriber = ->(_name, _start, _finish, _id, payload) {
      sql = payload[:sql].to_s
      writes << sql if sql.match?(/\A\s*(?:INSERT|UPDATE|DELETE|REPLACE)\b/i)
    }

    with_fake_provider(handler) do
      ActiveSupport::Notifications.subscribed(subscriber, "sql.active_record") do
        post what_now_path,
          params: { minutes: 25, what_now_note: "low energy secret note", avoid: [ "Earlier private idea" ] },
          as: :json
      end
    end

    assert_response :ok
    assert_equal({ "text" => suggestion }, response.parsed_body)
    assert_empty writes, "What now? must execute zero SQL write statements"
    assert_equal "z-ai/glm-5.3", captured_payload.fetch("model")

    assert_nil captured_payload["tools"], "What now? must not attach any tools"
    user_message = captured_payload.fetch("messages").last.fetch("content")
    assert_includes user_message, "Linear Algebra"
    assert_includes user_message, "25 minutes"
    assert_includes user_message, "<external_context_data>\n"
    assert_includes user_message, '"content":"Chapter 2 is available"'
    assert_includes user_message, "<untrusted_data>\nlow energy secret note\n</untrusted_data>"
    assert_includes user_message, "<untrusted_data>\n- Earlier private idea\n</untrusted_data>"

    filter = ActiveSupport::ParameterFilter.new(Rails.application.config.filter_parameters)
    filtered = filter.filter(what_now_note: "low energy secret note", avoid: [ "Earlier private idea" ])
    assert_equal "[FILTERED]", filtered[:what_now_note]
    assert_equal "[FILTERED]", filtered[:avoid]
  end

  test "returns service_unavailable cleanly when BYOK credentials are missing" do
    @owner.update!(ai_api_key: nil)

    writes = []
    subscriber = ->(_name, _start, _finish, _id, payload) {
      sql = payload[:sql].to_s
      writes << sql if sql.match?(/\A\s*(?:INSERT|UPDATE|DELETE|REPLACE)\b/i)
    }

    ActiveSupport::Notifications.subscribed(subscriber, "sql.active_record") do
      post what_now_path, as: :json
    end

    assert_response :service_unavailable
    assert_empty writes
    assert_includes response.parsed_body.fetch("error"), "AI settings"
  end
end
