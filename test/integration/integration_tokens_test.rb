require "test_helper"

class IntegrationTokensTest < ActionDispatch::IntegrationTest
  setup do
    User.create!(id: 1, timezone: "Europe/Helsinki")
  end

  test "the owner can issue a scoped credential and see it once" do
    assert_difference "IntegrationToken.count" do
      assert_difference "Event.count" do
        post integration_tokens_settings_path, params: { integration_token: { name: "StudyWidget", scopes: [ "read" ] } }
      end
    end
    assert_response :created
    assert_includes response.headers.fetch("Cache-Control"), "no-store"
    raw = css_select("#new-integration-token").sole.text
    token = IntegrationToken.authenticate(raw)
    assert_equal "StudyWidget", token.name
    assert token.scope?(:read)
    assert_not token.scope?(:timer)
    assert_not_equal raw, token.token_digest
    assert_nil IntegrationToken.authenticate(raw.succ)
    assert_nil IntegrationToken.authenticate(token.token_digest)

    event = Event.find_by!(op: "create_integration_token")
    assert_equal "owner", event.actor
    assert_equal token.id, event.entity_id
    assert_equal "StudyWidget", event.after.fetch("name")
    assert_equal [ "read" ], event.after.fetch("scopes")
    assert_not event.after.key?("token_digest")
    assert_not_includes event.after.to_json, raw

    get settings_path
    assert_response :success
    assert_select "button", "Revoke"
    assert_not_includes response.body, raw
    assert_not_includes response.body, token.token_digest

    get export_settings_path
    assert_response :success
    assert_not_includes response.body, token.token_digest
  end

  test "invalid permissions and names cannot create credentials" do
    assert_no_difference [ "IntegrationToken.count", "Event.count" ] do
      post integration_tokens_settings_path, params: { integration_token: { name: "widget", scopes: [ "admin" ] } }
      assert_response :unprocessable_entity
      assert_select "[role=alert]", /permission/

      post integration_tokens_settings_path, params: { integration_token: { name: "spaced name", scopes: [ "read" ] } }
      assert_response :unprocessable_entity
      assert_select "[role=alert]", /Name/
    end
  end

  test "revoking a token removes access and records the change once" do
    raw = Ops::CreateIntegrationToken.call(actor: "owner", name: "timer", scopes: [ "timer" ])
    token = IntegrationToken.authenticate(raw)

    assert_difference "Event.count" do
      delete integration_token_settings_path(token)
      assert_redirected_to settings_path(anchor: "settings-integrations")
      delete integration_token_settings_path(token)
    end

    assert_nil IntegrationToken.authenticate(raw)
    event = Event.find_by!(op: "revoke_integration_token")
    assert_equal "owner", event.actor
    assert_equal token.id, event.entity_id
    assert_not event.before.key?("token_digest")
    assert_nil event.after
  end

  test "connect your Muse creates a recommended token once and shows a setup prompt without the secret" do
    get settings_path
    assert_response :success
    assert_select "#settings-muse h2", "Connect your Muse"
    assert_select "#settings-muse p", /Works great with your Muse\. Give your Muse private access over your tailnet, so it can follow your studying/
    assert_select "#settings-muse textarea", /<studytrack-machine>\.<your-tailnet>\.ts\.net/
    assert_select "#settings-muse", /Everything on your tailnet is trusted.*Keep StudyTrack off the public internet/m
    assert_select "#settings-muse textarea", %r{use StudyTrack.s web pages as I would, or Ask StudyTrack}
    IntegrationsHelper::MUSE_OPTIONAL_SCOPES.each do |scope|
      assert_select "#settings-muse input[type=checkbox][value='#{scope}'][checked]"
    end

    assert_difference "IntegrationToken.count" do
      host! "studytrack.example-tailnet.ts.net"
      post integration_tokens_settings_path, params: { preset: "muse",
        integration_token: { name: "admin", scopes: [ "plan:write", "admin", "check_in:write" ] } }
    end
    assert_response :created
    assert_includes response.headers.fetch("Cache-Control"), "no-store"
    raw = css_select("#new-muse-token").sole.text
    assert_empty css_select("#new-integration-token")
    token = IntegrationToken.authenticate(raw)
    assert_equal "muse", token.name
    assert_equal %w[read context:write plan:write check_in:write], token.scopes
    prompt = css_select("#settings-muse textarea").sole.text
    assert_includes prompt, "Base URL: http://studytrack.example-tailnet.ts.net"
    assert_includes prompt, "/api/v1/agent/context.md"
    assert_includes prompt, "GET http://studytrack.example-tailnet.ts.net/api/v1/agent/guide.md"
    assert_not_includes prompt, "github.com"
    assert_includes prompt, "Never put the token in prompts"
    assert_not_includes prompt, raw

    assert_no_difference "IntegrationToken.count" do
      post integration_tokens_settings_path, params: { preset: "muse", integration_token: { scopes: [] } }
    end
    assert_response :unprocessable_entity

    get settings_path
    assert_select "#settings-muse", /Muse is connected/
    assert_select "#settings-muse", /Never used/
    assert_select "#settings-muse button", "Revoke"
    assert_not_includes response.body, raw

    token.touch_last_used!(2.minutes.ago)
    get settings_path
    assert_select "#settings-muse", /Last used 2 minutes ago/
  end

  test "management requires setup" do
    User.delete_all
    assert_no_difference "IntegrationToken.count" do
      post integration_tokens_settings_path, params: { integration_token: { name: "widget", scopes: [ "read" ] } }
    end
    assert_redirected_to setup_path
  end
end
