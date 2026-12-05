# Review page helpers: duration labels and the ECharts options for the trend and self-grade charts.
# Options are plain JSON (string formatters only) and name colours by token; the chart controller
# resolves "var(--token)" strings.
module ProgressHelper
  def review_elapsed_label(seconds)
    return "<1 min" if seconds.positive? && seconds < 60

    minutes_label((seconds / 60).floor)
  end

  def review_range_label(from, to)
    return from.strftime("%-d %b") if from == to

    from.month == to.month ? "#{from.day}–#{to.strftime('%-d %b')}" : "#{from.strftime('%-d %b')} – #{to.strftime('%-d %b')}"
  end

  # "▲ 18%" style change chip text and tone for the trend.
  def review_trend_tone(percent)
    return :flat if percent.nil? || percent.abs < 5

    percent.positive? ? :up : :down
  end

  # Daily hours as faint bars, the trailing 7-day average as a bold smooth line with a soft area, and
  # the planned 7-day average as a dashed line. The line ends on yesterday with a dot; today's bar is
  # a little stronger because it is still filling.
  def review_trend_option(overview)
    days = overview.chart_days
    averages = overview.rolling_averages
    last_index = days.rindex { |day| averages[day.date] }
    trend = review_trend_tone(overview.trend_percent)
    accent = { up: "var(--success)", down: "var(--emphasis)", flat: "var(--primary)" }.fetch(trend)
    hours = ->(value) { value&.round(2) }

    {
      animationDuration: 700,
      grid: { left: 2, right: 20, top: 18, bottom: 2, containLabel: true },
      tooltip: {
        trigger: "axis", axisPointer: { type: "line", lineStyle: { color: "var(--muted-foreground)", type: [ 3, 3 ] } },
        formatter: "{b}<br/>{a0}: {c0} h<br/>{a2}: {c2} h<br/>{a1}: {c1} h"
      },
      xAxis: {
        type: "category", data: days.map { |day| day.date.strftime("%-d %b") }, boundaryGap: true,
        axisLabel: { interval: 6, hideOverlap: true, margin: 10 }, axisLine: { show: false }
      },
      yAxis: { type: "value", minInterval: 1, splitNumber: 3, axisLabel: { formatter: "{value} h" } },
      series: [
        { name: "Studied", type: "bar", barWidth: "58%", barMinHeight: 0,
          data: days.map { |day|
            value = (day.seconds / 3600.0).round(2)
            day.today ? { value:, itemStyle: { opacity: 0.5 } } : value
          },
          itemStyle: { color: "var(--primary)", opacity: 0.2, borderRadius: [ 3, 3, 0, 0 ] },
          emphasis: { itemStyle: { opacity: 0.55 } } },
        { name: "Planned, 7-day avg", type: "line", symbol: "none", smooth: 0.3, z: 3,
          data: days.map { |day| hours.(averages[day.date]&.fetch(:planned)) },
          lineStyle: { type: [ 5, 4 ], width: 1.75, color: "var(--muted-foreground)" },
          itemStyle: { color: "var(--muted-foreground)" } },
        { name: "7-day average", type: "line", symbol: "none", smooth: 0.4, z: 4,
          data: days.map { |day| hours.(averages[day.date]&.fetch(:studied)) },
          lineStyle: { width: 3.5, color: "var(--primary)", cap: "round" }, itemStyle: { color: "var(--primary)" },
          areaStyle: { opacity: 0.22, color: { type: "linear", x: 0, y: 0, x2: 0, y2: 1,
            colorStops: [ { offset: 0, color: "var(--primary)" }, { offset: 1, color: "var(--card)" } ] } },
          markPoint: (last_index && {
            symbol: "circle", symbolSize: 12, silent: true, animation: false,
            itemStyle: { color: accent, borderColor: "var(--card)", borderWidth: 3 },
            label: { show: false },
            data: [ { coord: [ last_index, hours.(averages[days[last_index].date][:studied]) ] } ]
          }) }
      ]
    }
  end

  def review_trend_label(overview)
    average = overview.rolling_averages[overview.today - 1]
    parts = [ "Study hours per day over the last #{overview.chart_days.size} days" ]
    if average
      parts << "7-day average #{minutes_label((average[:studied] * 60).round)} a day, planned #{minutes_label((average[:planned] * 60).round)} a day"
    end
    percent = overview.trend_percent
    parts << "#{percent.abs}% #{percent.negative? ? 'below' : 'above'} the 4 weeks before" if percent
    parts.join(". ") + ". The table below lists weekly totals."
  end

  # Each check-in as a faint dot and a running average of the last seven as the line, so one bad
  # day reads as a dot, not a cliff.
  def review_grades_option(grades)
    values = grades.map(&:last)
    running = values.each_index.map { |index| (values[[ index - 6, 0 ].max..index].sum.to_f / [ index + 1, 7 ].min).round(2) }
    {
      animationDuration: 600,
      grid: { left: 2, right: 8, top: 10, bottom: 2, containLabel: true },
      tooltip: { trigger: "axis", formatter: "{b}<br/>{a0}: {c0} of 5<br/>{a1}: {c1}",
        axisPointer: { type: "line", lineStyle: { color: "var(--muted-foreground)", type: [ 3, 3 ] } } },
      xAxis: { type: "category", data: grades.map { |date, _| date.strftime("%-d %b") }, boundaryGap: false,
        axisLabel: { hideOverlap: true, margin: 10 }, axisLine: { show: false } },
      yAxis: { type: "value", min: 1, max: 5, interval: 1 },
      series: [
        { name: "Self-grade", type: "scatter", data: values, symbolSize: 7, z: 2,
          itemStyle: { color: "var(--highlight)", borderColor: "var(--highlight-border)", borderWidth: 1, opacity: 0.75 } },
        { name: "Running average", type: "line", data: running, smooth: 0.45, symbol: "none", z: 3,
          lineStyle: { width: 3, color: "var(--highlight-border)", cap: "round" }, itemStyle: { color: "var(--highlight-border)" },
          areaStyle: { opacity: 0.3, color: { type: "linear", x: 0, y: 0, x2: 0, y2: 1,
            colorStops: [ { offset: 0, color: "var(--highlight)" }, { offset: 1, color: "var(--card)" } ] } } }
      ]
    }
  end
end
