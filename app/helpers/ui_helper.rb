module UiHelper
  ICON_DIR = Rails.root.join("app/assets/images/icons")
  ICONS = Dir[ICON_DIR.join("*.svg")].to_h do |path|
    svg = File.read(path).sub(/<!--.*?-->\s*/m, "")
    [ File.basename(path, ".svg"), svg[/<svg.*?>(.*)<\/svg>/m, 1].strip ]
  end.freeze

  # Inline Lucide icon. Decorative by default; pass label: for a standalone meaningful icon.
  def icon(name, label: nil, class: nil)
    body = ICONS.fetch(name.to_s) { raise ArgumentError, "Unknown icon #{name}; vendor it into #{ICON_DIR}" }
    tag.svg(body.html_safe, # Vendored files only, never user input.
      class: [ "icon", binding.local_variable_get(:class) ], viewBox: "0 0 24 24", fill: "none",
      stroke: "currentColor", "stroke-linecap": "round", "stroke-linejoin": "round",
      role: (label ? "img" : nil), "aria-label": label, "aria-hidden": (label ? nil : "true"), focusable: "false")
  end

  # Button content: optional leading icon + text, without stray whitespace.
  def button_label(text, icon: nil)
    safe_join([ (icon(icon) if icon), text ].compact)
  end

  def minutes_label(minutes)
    minutes = minutes.to_i
    return "#{minutes} min" if minutes < 60

    hours, rest = minutes.divmod(60)
    rest.zero? ? "#{hours} h" : "#{hours} h #{rest} min"
  end
end
