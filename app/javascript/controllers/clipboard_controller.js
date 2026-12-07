import { Controller } from "@hotwired/stimulus"

// Copies the source element's text and confirms in the button label and a polite live region.
export default class extends Controller {
  static targets = ["source", "button", "status"]
  static values = { copied: { type: String, default: "Copied" } }

  async copy() {
    const text = this.sourceTarget.value ?? this.sourceTarget.textContent
    try {
      await navigator.clipboard.writeText(text.trim())
      this.#confirm(this.copiedValue)
    } catch {
      this.#select()
      this.#confirm("Press ⌘C or Ctrl+C to copy")
    }
  }

  #select() {
    if (typeof this.sourceTarget.select === "function") return this.sourceTarget.select()

    const range = document.createRange()
    range.selectNodeContents(this.sourceTarget)
    window.getSelection().removeAllRanges()
    window.getSelection().addRange(range)
  }

  #confirm(message) {
    if (this.hasStatusTarget) this.statusTarget.textContent = message
    if (!this.hasButtonTarget) return

    const label = this.buttonTarget.dataset.label ?? this.buttonTarget.textContent
    this.buttonTarget.dataset.label = label
    this.buttonTarget.textContent = message === this.copiedValue ? message : label
    clearTimeout(this.timer)
    this.timer = setTimeout(() => {
      this.buttonTarget.textContent = label
      if (this.hasStatusTarget) this.statusTarget.textContent = ""
    }, 2000)
  }
}
