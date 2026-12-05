require "test_helper"
require_relative "../support/fake_agent_provider"

class OnboardingTest < ActionDispatch::IntegrationTest
  include ActiveJob::TestHelper
  include FakeAgentProvider

  test "first visit sets up one owner, encrypts AI settings and opens course setup" do
    get root_path
    assert_redirected_to setup_path
    follow_redirect!
    assert_select "h1", "Set up StudyTrack"
    assert_select "#user_rollover_hour option[selected]", text: "05:00"
    assert_select "#user_timezone[data-prefill=true]"
    assert_select "legend", text: "Your courses", count: 0
    assert_select "input[type=password][name='user[password]']", count: 0

    assert_difference({ "User.count" => 1, "Course.count" => 0, "Event.count" => 1 }) do
      with_fake_provider(->(payload, _) {
        assert_equal "Reply OK.", payload.fetch("messages").last.fetch("content")
        validation_reply
      }) { post setup_path, params: setup_params }
    end
    assert_redirected_to onboarding_path
    follow_redirect!
    assert_select "h1", "What are you studying?"
    assert_select "a[href=?]", root_path, text: /Skip to Today/

    owner = User.sole
    assert_equal "Europe/Helsinki", owner.timezone
    assert_equal 5, owner.rollover_hour
    assert_equal "openai", owner.ai_provider
    assert_equal "gpt-5-mini", owner.ai_model
    assert_equal "sample-key", owner.ai_api_key
    row = User.connection_pool.with_connection do |connection|
      connection.select_one("SELECT ai_provider, ai_model, ai_api_key FROM users")
    end
    assert_not_includes row.values.join, "openai"
    assert_not_includes row.values.join, "gpt-5-mini"
    assert_not_includes row.values.join, "sample-key"
    assert_equal({ "id" => 1, "timezone" => "Europe/Helsinki", "rollover_hour" => 5 },
      Event.find_by!(op: "setup_owner").after)

    assert_no_difference "User.count" do
      post setup_path, params: setup_params
    end
    assert_redirected_to root_path
  end

  test "an invalid timezone cannot create an owner" do
    input = setup_params
    input[:user][:timezone] = "Invalid/Zone"
    assert_no_difference [ "User.count", "Event.count" ] do
      submit_setup(input)
    end
    assert_response :unprocessable_entity
    assert_select '[role="alert"]', /IANA timezone/
    assert_select "#user_ai_api_key[value]", count: 0
    assert_not User.exists?
  end

  test "setup requires a verified provider before creating an owner" do
    input = setup_params
    input[:user].except!(:ai_provider, :ai_model, :ai_api_key)
    assert_no_difference [ "User.count", "Course.count", "Event.count" ] do
      post setup_path, params: input
      assert_response :unprocessable_entity
      assert_select '[role="alert"]', /choose a supported provider/i

      with_fake_provider(->(*) { [ 401, { error: { message: "Invalid key" } } ] }) do
        post setup_path, params: setup_params
        assert_response :unprocessable_entity
        assert_select '[role="alert"]', /could not validate/
        assert_select "#user_ai_api_key[value]", count: 0
      end
    end
  end

  test "agent-led onboarding builds courses, coursework, and a first plan for today" do
    submit_setup
    owner = User.sole
    today = StudyDay.new(owner).date_at

    # Skipping to Today before adding courses leads cleanly back to onboarding.
    get root_path
    assert_response :success
    assert_select '[data-status-rule="no_courses"]'
    assert_select "a[href=?]", onboarding_path, text: /Set up with StudyTrack/

    # Long syllabus / Moodle dumps up to 16,000 characters are accepted.
    dump = "Linear Algebra syllabus\nMidterm on #{(today + 10).iso8601}.\nWeekly problem set PS1 due #{(today + 3).iso8601} at 16:00.\n" + ("Notes. " * 700)
    assert_operator dump.length, :>, 4000

    assert_enqueued_jobs 1, only: AgentTurnJob do
      post onboarding_agent_chat_path, params: { message: dump }
    end
    assert_redirected_to onboarding_path
    turn = AgentTurn.sole
    assert_equal "onboarding", turn.view_context["mode"]

    course_id = nil
    item_id = nil
    script = [
      ->(payload) {
        system_prompt = payload.fetch("messages").first.fetch("content")
        assert_includes system_prompt, "guiding the owner through setting up their courses"
        assert_includes payload.fetch("messages").last.fetch("content"), "Onboarding data (JSON):"
        tool_call("upsert_course", { name: "Linear Algebra", brief_md: "Weekly problem sets Fridays at 16:00." })
      },
      ->(payload) {
        result = JSON.parse(payload.fetch("messages").last.fetch("content"))
        course_id = result.fetch("id")
        assert_match(/\A#[0-9a-f]{6}\z/i, result.fetch("color"))
        tool_call("upsert_commitment", { course_id:, title: "PS1", due_on: (today + 3).iso8601, due_time: "16:00", kind: "submission" })
      },
      ->(_) {
        tool_call("upsert_list", {
          course_id:, name: "Problem sets", display: "checklist",
          items: [ { label: "PS1", source: "material", source_ref: "Weekly problem set PS1" } ]
        })
      },
      ->(payload) {
        result = JSON.parse(payload.fetch("messages").last.fetch("content"))
        item_id = result.fetch("items").first.fetch("id")
        text_reply("Set up Linear Algebra with PS1 due in 3 days. Want to add another course or plan today?")
      }
    ]
    run_script(script)

    get onboarding_path
    assert_response :success
    assert_select "h1", "Add more courses, or plan today"
    assert_select "#onboarding-progress", /Linear Algebra/
    assert_select "#onboarding-progress", /1 deadline, 1 item/
    assert_select "button", text: /Plan today/

    # Request a first plan for today.
    post onboarding_agent_chat_path, params: { message: "That's all my courses for now. Build a first plan for today." }
    assert_redirected_to onboarding_path

    run_script([
      ->(_) {
        tool_call("replan_day", {
          study_date: today.iso8601, operation_id: "onboard-today-1", expected_revision: 0,
          entries: [ { course_id:, minutes: 60 } ], item_ids: [ item_id ], decision: "agree"
        })
      },
      ->(_) { text_reply("Planned 60 minutes of Linear Algebra for today. Head to Today to start the timer.") }
    ])

    get onboarding_path
    assert_response :success
    assert_select "h1", "You’re set for today"
    assert_select "#onboarding-progress a[href=?]", root_path, text: /Go to Today/
    assert_select "button[aria-label='Undo plan for today']"

    assert_equal 60, Allocation.find_by!(study_date: today, course_id:).minutes
    assert_equal today, Item.find(item_id).planned_on
  end

  test "Today leads back to onboarding when courses have no coursework yet" do
    submit_setup
    Ops::UpsertCourse.call(actor: "owner", name: "Chemistry")

    get root_path
    assert_response :success
    assert_select "a[href=?]", onboarding_path, text: /Set up courses/
    assert_select "a[href=?]", edit_day_plan_path(StudyDay.new(User.sole).date_at), text: "Plan by hand"
  end

  test "onboarding shows assistant-off notice when credentials are cleared" do
    submit_setup
    User.sole.update!(ai_provider: nil, ai_model: nil, ai_api_key: nil)

    get onboarding_path
    assert_response :success
    assert_select "a[href=?]", settings_path, text: "Open Settings"

    post onboarding_agent_chat_path, params: { message: "Linear Algebra" }
    assert_redirected_to onboarding_path
    assert_match(/assistant is off/i, flash[:alert])
  end

  test "pages redirect to setup before an owner exists" do
    [ root_path, backup_path, courses_path, onboarding_path ].each do |path|
      get path
      assert_redirected_to setup_path, path
    end
  end

  test "AI settings reuse a key for the same provider and can remove it" do
    submit_setup

    validation = ->(_, headers) {
      assert_equal "Bearer new-key", headers.fetch("Authorization")
      validation_reply
    }
    assert_no_difference "Event.count" do
      with_fake_provider(validation) do
        patch settings_path, params: { user: { ai_provider: "openai", ai_model: "gpt-5-mini", ai_api_key: "new-key" } }
        assert_redirected_to settings_path
        patch settings_path, params: { user: { ai_provider: "openai", ai_model: "gpt-5-nano", ai_api_key: "" } }
        assert_redirected_to settings_path
      end

      patch settings_path, params: { user: { ai_provider: "gemini", ai_model: "gemini-2.5-flash" } }
      assert_response :unprocessable_entity
      assert_equal "gpt-5-nano", User.sole.ai_model

      patch settings_path, params: { user: { ai_provider: "", ai_model: "" } }
      assert_redirected_to settings_path
      assert_nil User.sole.ai_api_key
    end
  end

  test "AI settings validate and encrypt Fast and Course setup models with the same provider key" do
    submit_setup
    models = []
    validation = ->(payload, headers) {
      assert_equal "Bearer sample-key", headers.fetch("Authorization")
      models << payload.fetch("model")
      validation_reply
    }
    settings = {
      ai_provider: "openai",
      ai_model: "gpt-5-mini",
      ai_replan_model: "gpt-5-nano",
      ai_setup_model: "gpt-6.2-sol"
    }

    with_fake_provider(validation) { patch settings_path, params: { user: settings } }
    assert_redirected_to settings_path
    assert_equal %w[gpt-5-mini gpt-5-nano gpt-6.2-sol], models
    assert_equal "gpt-5-nano", User.sole.ai_replan_model
    assert_equal "gpt-6.2-sol", User.sole.ai_setup_model
    replan_cipher, setup_cipher = User.connection_pool.with_connection do |connection|
      connection.select_rows("SELECT ai_replan_model, ai_setup_model FROM users").sole
    end
    assert_not_includes replan_cipher, "gpt-5-nano"
    assert_not_includes setup_cipher, "gpt-6.2-sol"

    patch settings_path, params: { user: settings.merge(ai_replan_model: "z-ai/glm-5.3") }
    assert_response :unprocessable_entity
    assert_equal "gpt-5-nano", User.sole.ai_replan_model

    with_fake_provider(validation) { patch settings_path, params: { user: settings.merge(ai_replan_model: "", ai_setup_model: "") } }
    assert_redirected_to settings_path
    assert_nil User.sole.ai_replan_model
    assert_nil User.sole.ai_setup_model
  end

  test "study day settings can be updated from Settings and reject invalid timezones" do
    submit_setup

    patch study_day_settings_path, params: { user: { timezone: "America/New_York", rollover_hour: 4 } }
    assert_redirected_to settings_path
    assert_equal "America/New_York", User.sole.timezone
    assert_equal 4, User.sole.rollover_hour

    patch study_day_settings_path, params: { user: { timezone: "Mars/Olympus", rollover_hour: 4 } }
    assert_response :unprocessable_entity
    assert_equal "America/New_York", User.sole.timezone
  end

  test "model catalog endpoint works during setup and after setup" do
    post ai_models_path, params: { provider: "openai", live: "0" }, as: :json
    assert_response :ok
    body = response.parsed_body
    assert_equal "openai", body["provider"]
    assert body["models"].any? { |m| m["id"].present? && m["name"].present? }

    submit_setup
    post ai_models_path, params: { provider: "openrouter", live: "0" }, as: :json
    assert_response :ok
    assert response.parsed_body["models"].any? { |m| m["id"] == "deepseek/deepseek-v4-flash" }
  end

  private
    def submit_setup(input = setup_params)
      with_fake_provider(->(*) { validation_reply }) { post setup_path, params: input }
    end

    def setup_params
      {
        user: {
          timezone: "Europe/Helsinki", rollover_hour: 5,
          ai_provider: "openai", ai_model: "gpt-5-mini", ai_api_key: "sample-key"
        }
      }
    end

    def run_script(steps)
      index = 0
      with_fake_provider(->(payload, _) {
        step = steps.fetch(index)
        index += 1
        step.call(payload)
      }) { perform_enqueued_jobs(only: AgentTurnJob) }
      assert_equal steps.size, index
    end

    def tool_call(name, arguments, id: "call_#{SecureRandom.hex(4)}")
      [ 200, [
        { id: "chunk", choices: [ { delta: { tool_calls: [ { index: 0, id:, type: "function",
          function: { name:, arguments: arguments.to_json } } ] }, finish_reason: nil } ] },
        { id: "chunk", choices: [ { delta: {}, finish_reason: "tool_calls" } ], usage: { prompt_tokens: 40, completion_tokens: 15 } }
      ] ]
    end

    def text_reply(*chunks)
      frames = chunks.map { |text| { id: "chunk", choices: [ { delta: { content: text }, finish_reason: nil } ] } }
      frames << { id: "chunk", choices: [ { delta: {}, finish_reason: "stop" } ], usage: { prompt_tokens: 40, completion_tokens: 20 } }
      [ 200, frames ]
    end
end
