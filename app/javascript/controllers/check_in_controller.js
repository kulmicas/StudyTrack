import { Controller } from "@hotwired/stimulus"
import { Turbo } from "@hotwired/turbo-rails"

// The evening check-in form. Unsent answers are kept in the tab, so Today redrawing itself, a reload or
// a move between Today and the check-in page never loses them. In Today's banner it also folds: the
// questions open with the first grade or the button, and live updates to the page wait until it closes.
export default class extends Controller {
  static targets = ["opener", "questions"]
  static values = { draft: String }

  connect() {
    const draft = JSON.parse(sessionStorage.getItem(this.draftValue) || "null")
    if (!draft) return

    this.fields.forEach(field => {
      const values = draft.fields.filter(([name]) => name === field.name).map(([, value]) => value)
      if (field.matches("[type=radio], [type=checkbox]")) field.checked = values.includes(field.value)
      else field.value = values[0] ?? ""
      // A deadline that was picked may be gone by now.
      if (field.selectedIndex === -1) field.selectedIndex = 0
    })
    this.show(draft.open)
  }

  changed(event) {
    if (event.target.type === "radio") this.show(true)
    this.save()
  }

  toggle() {
    this.show(!this.open)
    this.save()
    if (this.open) this.questionsTarget.querySelector("textarea").focus()
    else {
      this.openerTarget.focus()
      if (this.held) Turbo.visit(window.location.href, { action: "replace" })
    }
  }

  submitted(event) {
    if (event.detail.success) sessionStorage.removeItem(this.draftValue)
  }

  hold(event) {
    if (!this.open || event.target.action !== "refresh") return

    event.preventDefault()
    this.held = true
  }

  show(open) {
    if (!this.hasQuestionsTarget) return

    this.questionsTarget.hidden = !open
    this.openerTarget.setAttribute("aria-expanded", open)
  }

  save() {
    const fields = [...new FormData(this.element)].filter(([name]) => this.fields.some(field => field.name === name))
    sessionStorage.setItem(this.draftValue, JSON.stringify({ open: this.open, fields }))
  }

  get open() { return this.hasQuestionsTarget && !this.questionsTarget.hidden }

  get fields() {
    return [...this.element.elements].filter(field => field.name.startsWith("check_in[") && field.type !== "hidden")
  }
}
