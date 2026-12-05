import { Controller } from "@hotwired/stimulus"

// "What should I do now?" dialog: collects available minutes and an optional note, posts to
// POST /what_now, and displays one concrete, read-only suggestion (with "Try another" via avoid[]).
export default class extends Controller {
  static targets = ["minutes", "note", "button", "another", "resultBox", "result"]
  static values = { url: String }

  connect() {
    this.prior = []
  }

  submit(event) {
    event.preventDefault()
    this.prior = []
    this.fetchSuggestion()
  }

  another() {
    this.fetchSuggestion()
  }

  async fetchSuggestion() {
    this.setLoading(true)
    this.resultBoxTarget.hidden = false
    this.resultTarget.textContent = "Thinking…"

    const selected = this.minutesTargets.find(input => input.checked)?.value || ""
    const payload = {
      minutes: selected || null,
      what_now_note: this.hasNoteTarget ? this.noteTarget.value.trim() : "",
      avoid: this.prior.slice(-5)
    }

    try {
      const response = await fetch(this.urlValue, {
        method: "POST",
        headers: {
          "Accept": "application/json",
          "Content-Type": "application/json",
          "X-CSRF-Token": document.querySelector("meta[name=csrf-token]")?.content
        },
        credentials: "same-origin",
        body: JSON.stringify(payload)
      })
      const body = await response.json().catch(() => ({}))
      const text = response.ok ? body.text : (body.error || "No suggestion right now. Try again in a moment.")
      this.resultTarget.textContent = text
      if (response.ok && body.text) {
        this.prior.push(body.text)
        if (this.hasAnotherTarget) this.anotherTarget.hidden = false
        const cardResult = document.getElementById("what-now-card-result")
        if (cardResult) {
          cardResult.textContent = body.text
          cardResult.hidden = false
        }
      }
    } catch {
      this.resultTarget.textContent = "No suggestion right now. Check your connection and try again."
    } finally {
      this.setLoading(false)
    }
  }

  setLoading(loading) {
    if (this.hasButtonTarget) this.buttonTarget.disabled = loading
    if (this.hasAnotherTarget) this.anotherTarget.disabled = loading
  }
}
