import { Controller } from "@hotwired/stimulus"

// Submits the surrounding form as soon as the control changes, so a tick or a range
// needs no separate Save button. Turbo follows the redirect and swaps the page.
export default class extends Controller {
  disconnect() {
    clearTimeout(this.timer)
  }

  submit(event) {
    const form = event.target.form
    if (!form) return

    // A range reports change on every arrow key; wait for the user to stop. A tick
    // submits on the next task, after its own activation settles.
    const delay = event.target.matches("input[type='range']") ? 300 : 0
    clearTimeout(this.timer)
    this.timer = setTimeout(() => form.requestSubmit(), delay)
  }
}
