require_relative "../../config/environment"
require_relative "../../test/support/fake_agent_provider"

extend FakeAgentProvider

# Keep ui_check / ui_screens offline-deterministic: use the built-in RubyLLM model catalogue.
Agent::ModelCatalog.singleton_class.define_method(:fetch_live) { |*| nil }

run lambda { |env|
  if env["REQUEST_METHOD"] == "POST" && env["PATH_INFO"] == "/setup"
    with_fake_provider(->(*) { validation_reply }) { Rails.application.call(env) }
  else
    Rails.application.call(env)
  end
}
Rails.application.load_server
