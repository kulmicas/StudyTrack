require "test_helper"

class Agent::ModelCatalogTest < ActiveSupport::TestCase
  setup do
    Rails.cache.clear
  end

  test "returns RubyLLM fallback models with context window and pricing" do
    result = Agent::ModelCatalog.for_provider("openrouter", live: false)

    assert_equal "catalog", result[:source]
    assert result[:models].size > 50
    assert result[:models].all? { |m| Agent::Provider.supported?("openrouter", m.id) }
    deepseek = result[:models].find { |m| m.id == "deepseek/deepseek-v4-flash" }
    assert deepseek
    assert deepseek.context_window.to_i.positive?
    assert deepseek.input_per_million.positive?
    assert deepseek.output_per_million.positive?
  end

  test "merges live OpenRouter models and converts per-token pricing to per-million" do
    live_payload = {
      "data" => [
        {
          "id" => "acme/test-model-2",
          "name" => "Acme Test Model 2",
          "context_length" => 256_000,
          "created" => 1_800_000_000,
          "supported_parameters" => %w[tools reasoning],
          "pricing" => {
            "prompt" => "0.0000005",
            "completion" => "0.000002",
            "input_cache_read" => "0.0000001"
          }
        }
      ]
    }

    result = stub_singleton(Agent::ModelCatalog, :get_json, ->(_url, headers: {}) { live_payload }) do
      Agent::ModelCatalog.for_provider("openrouter", refresh: true, live: true)
    end

    assert_equal "live", result[:source]
    entry = result[:models].find { |m| m.id == "acme/test-model-2" }
    assert entry
    assert_equal "Acme Test Model 2", entry.name
    assert_equal 256_000, entry.context_window
    assert_in_delta 0.5, entry.input_per_million, 0.0001
    assert_in_delta 2.0, entry.output_per_million, 0.0001
    assert_in_delta 0.1, entry.cache_read_per_million, 0.0001
    assert entry.reasoning
    assert entry.tool_calling
  end

  test "falls back to catalog when live fetch raises a network error" do
    result = stub_singleton(Agent::ModelCatalog, :get_json, ->(*) { raise SocketError, "offline" }) do
      Agent::ModelCatalog.for_provider("openrouter", refresh: true, live: true)
    end

    assert_equal "catalog", result[:source]
    assert result[:models].any?
  end

  test "pricing_for returns rates for catalog models and nil for unknown models" do
    rates = Agent::ModelCatalog.pricing_for("openrouter", "deepseek/deepseek-v4-flash")
    assert rates
    assert rates[:input_per_million].positive?
    assert rates[:output_per_million].positive?
  end

  test "pricing_for looks up OpenRouter models newer than the registry" do
    newer = { "data" => [ { "id" => "acme/brand-new", "name" => "Brand new", "pricing" => { "prompt" => "0.0000005", "completion" => "0.000002" } } ] }
    stub_singleton(Agent::ModelCatalog, :get_json, ->(_url, headers: {}) { newer }) do
      assert_equal [ 0.5, 2.0 ], Agent::ModelCatalog.pricing_for("openrouter", "acme/brand-new").values_at(:input_per_million, :output_per_million)
      assert_nil Agent::ModelCatalog.pricing_for("openrouter", "unknown/nonexistent-999")
    end
    Rails.cache.clear
    stub_singleton(Agent::ModelCatalog, :get_json, ->(*, **) { raise SocketError, "offline" }) do
      assert_nil Agent::ModelCatalog.pricing_for("openrouter", "acme/brand-new")
    end
  end

  private
    def stub_singleton(klass, method_name, replacement)
      singleton = klass.singleton_class
      original = singleton.instance_method(method_name)
      singleton.define_method(method_name, &replacement)
      yield
    ensure
      singleton.define_method(method_name, original) if original
    end
end
