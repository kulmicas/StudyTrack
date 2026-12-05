module SettingsHelper
  def format_usd(amount)
    value = amount.to_f
    return "$0.00" if value <= 0
    return "< $0.01" if value < 0.01

    format("$%.2f", value)
  end

  def format_tokens(count)
    value = count.to_i
    return "#{format("%.1f", value / 1_000_000.0).sub(/\.0\z/, "")}M" if value >= 1_000_000
    return "#{format("%.1f", value / 1_000.0).sub(/\.0\z/, "")}k" if value >= 1_000

    value.to_s
  end

  def format_context_window(tokens)
    value = tokens.to_i
    return nil unless value.positive?
    return "#{format("%.1f", value / 1_000_000.0).sub(/\.0\z/, "")}M ctx" if value >= 1_000_000
    return "#{(value / 1_000.0).round}k ctx" if value >= 1_000

    "#{value} ctx"
  end

  def format_model_pricing(entry)
    return nil unless entry&.input_per_million && entry&.output_per_million
    return "Free" if entry.input_per_million.zero? && entry.output_per_million.zero?

    "#{format_per_million(entry.input_per_million)} / #{format_per_million(entry.output_per_million)} per 1M"
  end

  private
    def format_per_million(rate)
      value = rate.to_f
      return "$0" if value.zero?
      return format("$%.3f", value).sub(/0+\z/, "") if value < 0.01
      return format("$%.2f", value).sub(/\.00\z/, "") if value < 10

      format("$%.1f", value).sub(/\.0\z/, "")
    end
end
