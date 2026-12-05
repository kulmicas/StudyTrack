import { Controller } from "@hotwired/stimulus"

// Renders an Apache ECharts chart from a JSON option the server provides:
//   <div data-controller="chart" data-chart-option-value="<%= option.to_json %>"></div>
// (use the `chart_tag` helper). The StudyTrack theme comes from the CSS custom properties in
// app/assets/tailwind/application.css, so charts follow the tokens. ECharts is loaded lazily, only on
// pages that have a chart. Handles resize, reduced motion, and Turbo caching/navigation.
// Any string value of the form "var(--token)" in the option is replaced by that token's value, so
// server-built options can name colours by token instead of hex.
let echartsModule

async function loadECharts() {
  echartsModule ||= import("echarts")
  return echartsModule
}

function token(name, fallback) {
  return getComputedStyle(document.documentElement).getPropertyValue(name).trim() || fallback
}

function theme() {
  const ink = token("--foreground", "#0f172a")
  const muted = token("--muted-foreground", "#56657a")
  const border = token("--border", "#e3e8ef")
  const font = getComputedStyle(document.body).fontFamily
  const palette = Array.from({ length: 8 }, (_, index) => token(`--course-${index + 1}`, "#8b7cf6"))
  const axis = {
    axisLine: { lineStyle: { color: border } },
    axisTick: { show: false },
    axisLabel: { color: muted, fontSize: 11, fontFamily: font },
    splitLine: { lineStyle: { color: border, type: [ 3, 3 ] } },
    nameTextStyle: { color: muted, fontSize: 11 }
  }
  return {
    color: palette,
    backgroundColor: "transparent",
    textStyle: { fontFamily: font, color: ink },
    title: { textStyle: { color: ink, fontWeight: 600 } },
    legend: { textStyle: { color: muted, fontSize: 12 }, icon: "circle", itemWidth: 8, itemHeight: 8, itemGap: 16 },
    grid: { left: 8, right: 8, top: 16, bottom: 8, containLabel: true },
    categoryAxis: axis,
    valueAxis: { ...axis, axisLine: { show: false } },
    timeAxis: axis,
    tooltip: {
      backgroundColor: token("--popover", "#ffffff"),
      borderColor: border,
      borderWidth: 1,
      padding: [ 8, 12 ],
      textStyle: { color: ink, fontSize: 12, fontFamily: font },
      extraCssText: "border-radius: 10px; box-shadow: 0 16px 40px -8px rgb(15 23 42 / 0.2);"
    },
    visualMap: { textStyle: { color: muted, fontSize: 11 } },
    gauge: { axisLine: { lineStyle: { color: [ [ 1, border ] ] } } }
  }
}

function resolveTokens(value) {
  if (typeof value === "string") {
    const match = value.match(/^var\((--[\w-]+)\)$/)
    return match ? token(match[1], value) : value
  }
  if (Array.isArray(value)) return value.map(resolveTokens)
  if (value && typeof value === "object") {
    return Object.fromEntries(Object.entries(value).map(([ key, item ]) => [ key, resolveTokens(item) ]))
  }
  return value
}

export default class extends Controller {
  static values = { option: Object, renderer: { type: String, default: "svg" } }

  async connect() {
    const echarts = await loadECharts()
    if (!this.element.isConnected) return

    echarts.registerTheme("studytrack", theme())
    this.chart = echarts.init(this.element, "studytrack", { renderer: this.rendererValue })
    this.render()
    this.resizeObserver = new ResizeObserver(() => this.chart?.resize())
    this.resizeObserver.observe(this.element)
    this.beforeCache = () => this.dispose()
    document.addEventListener("turbo:before-cache", this.beforeCache)
  }

  disconnect() {
    this.dispose()
  }

  optionValueChanged() {
    if (this.chart) this.render()
  }

  render() {
    const reduced = window.matchMedia("(prefers-reduced-motion: reduce)").matches
    const option = { aria: { enabled: true }, ...resolveTokens(this.optionValue) }
    if (reduced) option.animation = false
    this.chart.setOption(option, { notMerge: true })
  }

  dispose() {
    this.resizeObserver?.disconnect()
    document.removeEventListener("turbo:before-cache", this.beforeCache)
    this.chart?.dispose()
    this.chart = null
  }
}
