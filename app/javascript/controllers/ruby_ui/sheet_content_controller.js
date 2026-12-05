import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static values = { closeMedia: String }

  connect() {
    if (this.hasCloseMediaValue) {
      this.media = window.matchMedia(this.closeMediaValue)
      this.media.addEventListener("change", this.closeWhenMatched)
    }
    this.closeWhenMatched()
  }

  disconnect() {
    this.media?.removeEventListener("change", this.closeWhenMatched)
  }

  closeWhenMatched = () => {
    if (this.media?.matches) this.close()
  }

  closeOnBackdrop(event) {
    if (event.target !== this.element) return

    const { left, right, top, bottom } = this.element.getBoundingClientRect()
    if (event.clientX < left || event.clientX >= right || event.clientY < top || event.clientY >= bottom) {
      this.close()
    }
  }

  close() {
    this.element.close()
  }

  remove() {
    this.element.remove()
  }
}
