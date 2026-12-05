require "test_helper"
require_relative "../support/fake_agent_provider"

class StudyPreferencesAndTourTest < ActionDispatch::IntegrationTest
  include FakeAgentProvider

  setup do
    @owner = User.create!(id: 1, timezone: "Europe/Helsinki", rollover_hour: 5,
      ai_provider: "openrouter", ai_model: "deepseek/deepseek-v4-flash", ai_api_key: "fake-key")
    @course = Ops::UpsertCourse.call(actor: "owner", name: "Organic Chemistry", color: "#19a7ce")
  end

  test "owner can add and remove standing preferences from Settings" do
    post study_preferences_path, params: { study_preference: { label: "Never study on Sundays" } }
    assert_redirected_to settings_path(anchor: "settings-preferences-title")
    pref = StudyPreference.active.sole
    assert_equal "Never study on Sundays", pref.label

    # Case-insensitive duplicate is idempotent.
    assert_no_difference "StudyPreference.active.count" do
      post study_preferences_path, params: { study_preference: { label: "never study on sundays" } }
    end

    get settings_path
    assert_response :success
    assert_select "section[aria-labelledby=settings-preferences-title]", /Never study on Sundays/

    delete study_preference_path(pref)
    assert_redirected_to settings_path(anchor: "settings-preferences-title")
    assert_empty StudyPreference.active
  end

  test "agent can save and remove standing preferences with Undo and planning context sees them" do
    conversation = @owner.agent_conversations.create!
    turn = Ops::SubmitAgentTurn.call(actor: "owner", owner: @owner, conversation:,
      message: "Remember that I never study on Sundays.", view_context: { view: "today" })

    steps = [
      ->(_) { tool_call("upsert_preference", { label: "Never study on Sundays" }) },
      ->(_) { text_reply("Saved: I'll keep Sundays free when planning.") }
    ]
    index = 0
    with_fake_provider(->(_payload, _headers) { step = steps.fetch(index); index += 1; step.call(_payload) }) do
      Agent::Runner.new(turn).call
    end

    assert turn.reload.completed?
    pref = StudyPreference.active.sole
    assert_equal "Never study on Sundays", pref.label

    planning = Agent::ViewContext.new(@owner).planning
    assert_equal [ { id: pref.id, label: "Never study on Sundays" } ], planning[:standing_preferences]

    get agent_chat_path(conversation_id: conversation.id)
    assert_response :success
    assert_select "ul[aria-label=Changes] li" do
      assert_select "p", "Saved preference"
      assert_select "p", "Never study on Sundays"
    end

    event = Event.by_agent.find_by!(agent_turn: turn, entity_type: "StudyPreference")
    Ops::UndoAgentEvent.call(actor: "owner", event_id: event.id)
    assert_empty StudyPreference.active
  end

  test "welcome tour appears for a new owner with courses, dismisses cleanly, and replays on demand" do
    get root_path
    assert_response :success
    assert_select "section[aria-labelledby=welcome-tour-title]", /Quick tour/

    patch tour_settings_path, params: { dismissed: "1" }
    assert_redirected_to root_path
    assert @owner.reload.tour_dismissed_at.present?

    get root_path
    assert_response :success
    assert_select "section[aria-labelledby=welcome-tour-title]", count: 0

    get root_path(tour: 1)
    assert_response :success
    assert_select "section[aria-labelledby=welcome-tour-title]", /Quick tour/
  end

  test "syllabus extract endpoint parses uploaded PDFs and rejects invalid uploads" do
    tmp = Tempfile.new([ "syllabus", ".pdf" ])
    tmp.binmode
    tmp.write(minimal_pdf("Organic Chemistry Lab Report due Friday"))
    tmp.rewind

    post syllabus_extract_path, params: { file: Rack::Test::UploadedFile.new(tmp.path, "application/pdf") }
    assert_response :ok
    body = response.parsed_body
    assert_equal 1, body["pages"]
    assert_includes body["text"], "Organic Chemistry Lab Report due Friday"

    bad = Tempfile.new([ "bad", ".pdf" ])
    bad.write("not a pdf")
    bad.rewind
    post syllabus_extract_path, params: { file: Rack::Test::UploadedFile.new(bad.path, "application/pdf") }
    assert_response :unprocessable_entity
    assert response.parsed_body["error"].present?
  ensure
    tmp&.close!
    bad&.close!
  end

  private
    def tool_call(name, arguments)
      [ 200, [
        { id: "call-#{SecureRandom.hex(4)}", choices: [ { delta: { role: "assistant",
          tool_calls: [ { index: 0, id: "tc-#{SecureRandom.hex(4)}", type: "function",
            function: { name:, arguments: arguments.to_json } } ] }, finish_reason: "tool_calls" } ] },
        { id: "call-usage", choices: [], usage: { prompt_tokens: 100, completion_tokens: 20 } }
      ] ]
    end

    def text_reply(text)
      [ 200, [
        { id: "reply-#{SecureRandom.hex(4)}", choices: [ { delta: { role: "assistant", content: text }, finish_reason: "stop" } ] },
        { id: "reply-usage", choices: [], usage: { prompt_tokens: 120, completion_tokens: 30 } }
      ] ]
    end

    def minimal_pdf(text)
      stream = "BT /F1 12 Tf 72 720 Td (#{text}) Tj ET"
      objects = [
        "1 0 obj\n<< /Type /Catalog /Pages 2 0 R >>\nendobj\n",
        "2 0 obj\n<< /Type /Pages /Kids [3 0 R] /Count 1 >>\nendobj\n",
        "3 0 obj\n<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Contents 4 0 R /Resources << /Font << /F1 5 0 R >> >> >>\nendobj\n",
        "4 0 obj\n<< /Length #{stream.bytesize} >>\nstream\n#{stream}\nendstream\nendobj\n",
        "5 0 obj\n<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>\nendobj\n"
      ]
      pdf = +"%PDF-1.4\n"
      offsets = [ 0 ]
      objects.each { |obj| offsets << pdf.bytesize; pdf << obj }
      xref_offset = pdf.bytesize
      pdf << "xref\n0 #{objects.size + 1}\n0000000000 65535 f \n"
      offsets[1..].each { |offset| pdf << format("%010d 00000 n \n", offset) }
      pdf << "trailer\n<< /Size #{objects.size + 1} /Root 1 0 R >>\nstartxref\n#{xref_offset}\n%%EOF\n"
      pdf
    end
end
