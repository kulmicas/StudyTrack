import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["step", "dot", "counter", "back", "next", "finish"]

  connect() {
    this.index = 0
    this.render()
  }

  next() {
    if (this.index < this.stepTargets.length - 1) {
      this.index += 1
      this.render()
    }
  }

  back() {
    if (this.index > 0) {
      this.index -= 1
      this.render()
    }
  }

  jump(event) {
    const target = Number(event.currentTarget.dataset.index)
    if (Number.isInteger(target) && target >= 0 && target < this.stepTargets.length) {
      this.index = target
      this.render()
    }
  }

  render() {
    const last = this.stepTargets.length - 1
    this.stepTargets.forEach((el, i) => { el.hidden = i !== this.index })
    this.dotTargets.forEach((dot, i) => {
      const current = i === this.index
      dot.classList.toggle("bg-primary", current)
      dot.classList.toggle("w-5", current)
      dot.classList.toggle("bg-border", !current)
      dot.classList.toggle("w-2", !current)
    })
    if (this.hasCounterTarget) this.counterTarget.textContent = `Step ${this.index + 1} of ${this.stepTargets.length}`
    if (this.hasBackTarget) this.backTarget.disabled = this.index === 0
    if (this.hasNextTarget) this.nextTarget.hidden = this.index === last
    if (this.hasFinishTarget) this.finishTarget.hidden = this.index !== last
  }
}
