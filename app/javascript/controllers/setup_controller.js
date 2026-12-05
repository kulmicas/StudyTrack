import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["step", "timezone", "enhancement", "back", "next", "finish", "indicator"]

  connect() {
    // Validate each step before hiding it, including when Enter submits the form.
    this.element.noValidate = true
    this.index = 0
    const timezone = Intl.DateTimeFormat().resolvedOptions().timeZone
    if (this.timezoneTarget.dataset.prefill === "true" && timezone) {
      this.timezoneTarget.value = timezone
    }

    this.enhancementTargets.forEach(element => { element.hidden = false })
    this.showStep()
  }

  showStep(focus = false) {
    this.stepTargets.forEach((step, index) => { step.hidden = index !== this.index })
    this.backTarget.hidden = this.index === 0
    this.nextTarget.hidden = this.index === this.stepTargets.length - 1
    this.finishTarget.hidden = !this.nextTarget.hidden
    this.indicatorTargets.forEach((indicator, index) => {
      indicator.toggleAttribute("data-complete", index < this.index)
      if (index === this.index) indicator.setAttribute("aria-current", "step")
      else indicator.removeAttribute("aria-current")
    })
    if (focus) this.stepTargets[this.index].querySelector("input:not([type=color]):not([type=hidden]), select")?.focus()
  }

  next() {
    if (this.validateStep(this.index)) {
      this.index += 1
      this.showStep(true)
    }
  }

  back() {
    this.index -= 1
    this.showStep(true)
  }

  verify(event) {
    if (!this.nextTarget.hidden) {
      event.preventDefault()
      this.next()
      return
    }

    for (const index of this.stepTargets.keys()) {
      if (!this.validateStep(index)) {
        event.preventDefault()
        return
      }
    }
  }

  validateStep(index) {
    const step = this.stepTargets[index]
    const invalid = step.querySelector(":invalid")
    if (invalid) {
      this.index = index
      this.showStep()
      invalid.reportValidity()
      return false
    }

    const emptyPicker = step.querySelector('[data-ai-models-required="true"][data-ai-models-empty="true"]')
    if (emptyPicker) {
      this.index = index
      this.showStep()
      const err = emptyPicker.querySelector('[data-ai-models-target="error"]')
      if (err) {
        err.textContent = "Choose a model before continuing."
        err.hidden = false
      }
      emptyPicker.querySelector('[data-ai-models-target="trigger"]')?.focus()
      return false
    }

    return true
  }
}
