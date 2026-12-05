require "test_helper"

class AiUsageTest < ActiveSupport::TestCase
  setup do
    @owner = User.create!(id: 1, timezone: "Europe/Helsinki", rollover_hour: 5)
  end

  test "record! estimates cost from catalog pricing and skips zero-token runs" do
    assert_nil AiUsage.record!(provider: "openrouter", model: "deepseek/deepseek-v4-flash",
      kind: "chat", input_tokens: 0, output_tokens: 0)

    usage = AiUsage.record!(
      provider: "openrouter",
      model: "deepseek/deepseek-v4-flash",
      kind: "chat",
      input_tokens: 100_000,
      output_tokens: 20_000
    )

    assert usage.persisted?
    assert_equal 100_000, usage.input_tokens
    assert_equal 20_000, usage.output_tokens
    assert usage.cost_usd.positive?
  end

  test "summary aggregates today, 30-day, all-time, and per-model breakdown" do
    now = Time.zone.parse("2026-12-01 15:00:00 +0200")
    study_day = StudyDay.new(@owner)

    AiUsage.create!(provider: "openrouter", model: "deepseek/deepseek-v4-flash", kind: "chat",
      input_tokens: 10_000, output_tokens: 2_000, cost_usd: 0.015, created_at: now - 1.hour)
    AiUsage.create!(provider: "openrouter", model: "z-ai/glm-5.3", kind: "onboarding",
      input_tokens: 30_000, output_tokens: 5_000, cost_usd: 0.04, created_at: now - 5.days)
    AiUsage.create!(provider: "openrouter", model: "z-ai/glm-5.3", kind: "check_in",
      input_tokens: 20_000, output_tokens: 3_000, cost_usd: 0.12, created_at: now - 45.days)

    summary = AiUsage.summary(study_day:, now:)

    assert_in_delta 0.015, summary.today_cost, 0.0001
    assert_equal 1, summary.today_calls
    assert_in_delta 0.055, summary.month_cost, 0.0001
    assert_equal 2, summary.month_calls
    assert_equal 47_000, summary.month_tokens
    assert_in_delta 0.175, summary.all_time_cost, 0.0001
    assert_equal 3, summary.all_time_calls
    assert_equal %w[z-ai/glm-5.3 deepseek/deepseek-v4-flash], summary.by_model.map(&:model)
  end
end
