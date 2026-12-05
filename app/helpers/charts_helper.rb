module ChartsHelper
  # An ECharts chart rendered by the `chart` Stimulus controller. `option` is a plain ECharts option
  # hash (JSON-safe: use string formatters like "{c} h", not functions). `label` is the accessible
  # name; pair important charts with a table fallback.
  def chart_tag(option, label:, height: 240, **attributes)
    tag.div(**attributes, role: "img", aria: { label: }, style: "height: #{Integer(height)}px",
      data: { controller: "chart", chart_option_value: option.to_json, **attributes.fetch(:data, {}) })
  end
end
