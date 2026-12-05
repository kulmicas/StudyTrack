# Token counts and estimated USD spend for StudyTrack's persisted AI runs (chat, check-in,
# Re-plan, onboarding, and syllabus import). Ephemeral "What now?" calls stay completely untracked.
class AiUsage < ApplicationRecord
  KINDS = %w[chat check_in replan onboarding course_intake].freeze

  Summary = Data.define(:today_cost, :month_cost, :all_time_cost, :today_calls, :month_calls,
    :all_time_calls, :month_tokens, :by_model)
  ModelRow = Data.define(:provider, :model, :calls, :input_tokens, :output_tokens, :cost_usd)

  validates :provider, :model, presence: true
  validates :kind, inclusion: { in: KINDS }

  def self.record!(provider:, model:, kind:, input_tokens: 0, output_tokens: 0, cache_read_tokens: 0, cache_write_tokens: 0)
    return if provider.blank? || model.blank?

    in_tok = input_tokens.to_i
    out_tok = output_tokens.to_i
    read_tok = cache_read_tokens.to_i
    write_tok = cache_write_tokens.to_i
    return if (in_tok + out_tok + read_tok + write_tok).zero?

    cost = estimate_cost(provider:, model:, input_tokens: in_tok, output_tokens: out_tok,
      cache_read_tokens: read_tok, cache_write_tokens: write_tok)
    create!(provider:, model:, kind:, input_tokens: in_tok, output_tokens: out_tok,
      cache_read_tokens: read_tok, cache_write_tokens: write_tok, cost_usd: cost)
  rescue StandardError => error
    Rails.logger.warn("AiUsage.record! skipped: #{error.class}: #{error.message}")
    nil
  end

  def self.estimate_cost(provider:, model:, input_tokens:, output_tokens:, cache_read_tokens: 0, cache_write_tokens: 0)
    rates = Agent::ModelCatalog.pricing_for(provider, model)
    return nil unless rates

    input_rate = rates[:input_per_million].to_f
    output_rate = rates[:output_per_million].to_f
    cache_read_rate = (rates[:cache_read_per_million] || input_rate).to_f
    cache_write_rate = (rates[:cache_write_per_million] || input_rate).to_f
    total = (input_tokens * input_rate +
      output_tokens * output_rate +
      cache_read_tokens * cache_read_rate +
      cache_write_tokens * cache_write_rate) / 1_000_000.0
    total.round(6)
  end

  def self.summary(study_day:, now: Time.current)
    today_interval = study_day.interval(study_day.date_at(now))
    month_cutoff = now - 30.days

    today_scope = where(created_at: today_interval)
    month_scope = where(created_at: month_cutoff..)

    by_model = month_scope.group(:provider, :model)
      .pluck(:provider, :model, Arel.sql("COUNT(*)"), Arel.sql("SUM(input_tokens + cache_read_tokens + cache_write_tokens)"),
        Arel.sql("SUM(output_tokens)"), Arel.sql("SUM(COALESCE(cost_usd, 0))"))
      .map { |provider, model, calls, input_tokens, output_tokens, cost_usd|
        ModelRow.new(provider:, model:, calls: calls.to_i, input_tokens: input_tokens.to_i,
          output_tokens: output_tokens.to_i, cost_usd: cost_usd.to_f)
      }.sort_by { |row| [ -row.cost_usd, -row.calls, row.model ] }.first(8)

    Summary.new(
      today_cost: today_scope.sum(:cost_usd).to_f,
      month_cost: month_scope.sum(:cost_usd).to_f,
      all_time_cost: sum(:cost_usd).to_f,
      today_calls: today_scope.count,
      month_calls: month_scope.count,
      all_time_calls: count,
      month_tokens: month_scope.sum("input_tokens + output_tokens + cache_read_tokens + cache_write_tokens").to_i,
      by_model:
    )
  end
end
