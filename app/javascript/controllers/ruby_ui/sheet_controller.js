import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["content"]

  static values = { open: false }

  connect() {
    if (this.openValue) this.open()
  }

  open(event) {
    const dialog = this.contentTarget.content.firstElementChild.cloneNode(true)
    event?.target.closest("button")?.focus({ preventScroll: true })
    document.body.append(dialog)
    dialog.showModal()
  }
}
