import { Controller } from "@hotwired/stimulus"

// Uploads a PDF or text file into any syllabus textarea, extracting PDF text via /syllabus_extract.
export default class extends Controller {
  static targets = ["input", "status"]
  static values = { endpoint: String }

  async load(event) {
    const file = event.target.files?.[0]
    if (!file || !this.hasInputTarget) return

    const isPdf = file.type === "application/pdf" || file.name.toLowerCase().endsWith(".pdf")
    try {
      let extracted, pages = null, truncated = false
      if (isPdf) {
        this.report(`Reading ${file.name}…`)
        const body = new FormData()
        body.append("file", file)
        const token = document.querySelector('meta[name="csrf-token"]')?.content
        const response = await fetch(this.endpointValue, {
          method: "POST",
          headers: { Accept: "application/json", ...(token ? { "X-CSRF-Token": token } : {}) },
          body
        })
        const data = await response.json()
        if (!response.ok) {
          this.report(data.error || `Could not read ${file.name}.`)
          return
        }
        extracted = (data.text || "").trim()
        pages = data.pages
        truncated = Boolean(data.truncated)
      } else {
        extracted = (await file.text()).trim()
      }

      if (!extracted) {
        this.report(`${file.name} is empty.`)
        return
      }

      const max = Number(this.inputTarget.maxLength) || 16000
      const current = this.inputTarget.value.trim()
      const combined = current ? `${current}\n\n${extracted}` : extracted
      const trimmed = truncated || combined.length > max
      this.inputTarget.value = combined.length > max ? combined.slice(0, max) : combined

      const pageNote = pages ? ` (${pages} ${pages === 1 ? "page" : "pages"})` : ""
      this.report(trimmed
        ? `Added ${file.name}${pageNote} (trimmed to ${max.toLocaleString()} characters).`
        : `Added ${file.name}${pageNote}.`)
      this.inputTarget.focus()
    } catch {
      this.report(`Could not read ${file.name}.`)
    } finally {
      event.target.value = ""
    }
  }

  report(message) {
    if (this.hasStatusTarget) this.statusTarget.textContent = message
  }
}
