import { Controller } from "@hotwired/stimulus"
import { Turbo } from "@hotwired/turbo-rails"

// Navigation Timing entries and performance.now() are both measured from
// performance.timeOrigin, which Turbo deliberately keeps for the life of the
// document. Each Turbo navigation therefore records when its fetched body
// arrived; on a full page load the navigation entry says when the response
// started arriving.
const RENDER_WINDOW = 5000
let bodyReceivedAt = null

document.addEventListener("turbo:before-render", () => {
  bodyReceivedAt = performance.now()
}, { capture: true })

export default class extends Controller {
  static targets = ["elapsed", "minutes", "progress", "ring", "duration", "subscription"]
  static values = { serverNow: Number, rollover: Number, evening: Number, startedAt: Number }

  connect() {
    this.refreshing = false
    this.syncClock()
    this.tick()
    this.interval = window.setInterval(() => this.tick(), 250)

    // A timer could have changed while this tab was disconnected.
    const source = this.subscriptionTarget
    let connectedOnce = source.hasAttribute("connected")
    this.subscriptionObserver = new MutationObserver(() => {
      if (!source.hasAttribute("connected")) return
      if (connectedOnce) this.refresh()
      connectedOnce = true
    })
    this.subscriptionObserver.observe(source, { attributeFilter: ["connected"] })
  }

  disconnect() {
    window.clearInterval(this.interval)
    this.subscriptionObserver.disconnect()
  }

  // The server timestamp applies from the moment the response reached the
  // browser, not from when Stimulus connected after rendering the page.
  // Anchoring on the response avoids both the render-to-connect lag and the
  // backwards jump a fresh server value would otherwise cause on refresh.
  syncClock() {
    const connectedAt = performance.now()
    const navigation = performance.getEntriesByType("navigation")[0]
    const anchor = [ bodyReceivedAt, navigation?.responseStart ]
      .find(timestamp => this.recent(timestamp, connectedAt))

    this.clockOffset = this.serverNowValue - (anchor ?? connectedAt)
  }

  recent(timestamp, connectedAt) {
    return typeof timestamp === "number" && Number.isFinite(timestamp) &&
      timestamp >= 0 && timestamp <= connectedAt && connectedAt - timestamp <= RENDER_WINDOW
  }

  tick() {
    const now = this.clockOffset + performance.now()

    if (now >= this.rolloverValue && !document.hidden) {
      this.refresh()
      return
    }
    // The evening check-in takes the lead then. An open dialog may hold something the owner typed.
    if (this.hasEveningValue && now >= this.eveningValue && !document.hidden && !document.querySelector("dialog[open]")) {
      this.refresh()
      return
    }
    if (!this.hasStartedAtValue) return

    const dayElapsed = (Math.min(now, this.rolloverValue) - this.serverNowValue) / 1000
    const elapsed = (now - this.startedAtValue) / 1000
    this.elapsedTarget.textContent = this.elapsedTarget.dataset.format === "clock" ? this.formatClock(elapsed) : this.formatDuration(elapsed)
    this.durationTargets.forEach(target => {
      target.textContent = this.formatDuration(Number(target.dataset.seconds) + dayElapsed)
    })
    this.minutesTargets.forEach(target => {
      target.textContent = Math.floor((Number(target.dataset.seconds) + dayElapsed) / 60)
    })
    this.progressTargets.forEach(target => {
      target.value = Math.floor((Number(target.dataset.seconds) + dayElapsed) / 60)
    })
    this.ringTargets.forEach(target => {
      const minutes = Math.floor((Number(target.dataset.seconds) + dayElapsed) / 60)
      const ratio = minutes / Number(target.dataset.max)
      target.style.setProperty("--p", Math.min(ratio, 1))
      target.classList.toggle("is-complete", ratio >= 1)
      const label = target.querySelector(".ring__label")
      if (label) label.textContent = `${Math.floor(ratio * 100)}%`
    })
  }

  refresh() {
    // Someone is writing in the check-in banner; it catches up when that closes.
    if (this.refreshing || document.querySelector("#check-in-questions:not([hidden])")) return

    this.refreshing = true
    Turbo.visit(window.location.href, { action: "replace" })
  }

  // "12:18" under an hour, "1:02:03" above (TodayHelper#clock_label).
  formatClock(seconds) {
    seconds = Math.max(Math.floor(seconds), 0)
    const hours = Math.floor(seconds / 3600)
    const rest = [Math.floor(seconds / 60) % 60, seconds % 60].map(value => String(value).padStart(2, "0")).join(":")
    return hours ? `${hours}:${rest}` : rest
  }

  formatDuration(seconds) {
    seconds = Math.max(Math.floor(seconds), 0)
    return [Math.floor(seconds / 3600), Math.floor(seconds / 60) % 60, seconds % 60]
      .map(value => String(value).padStart(2, "0")).join(":")
  }
}
