import { Controller } from "@hotwired/stimulus"

// The chat pages (check-in and Ask StudyTrack). Replies stream in through Turbo broadcasts that
// replace a turn by id; this controller polls while a reply is in flight (or after the cable
// reconnects) so a missed broadcast never leaves a turn stuck, clears the composer after a send and
// brings a new turn into view after the page morphs.
export default class extends Controller {
  static targets = ["subscription", "thread", "input", "fileStatus"]
  static values = { scroll: Boolean }

  connect() {
    this.lastTurn = this.latestTurnId()
    this.interval = window.setInterval(() => {
      if (this.element.querySelector("[data-chat-active]")) this.recover()
    }, 4000)
    if (this.composerMatches(window.location.hash)) {
      requestAnimationFrame(() => this.focusComposer())
    } else if (this.scrollValue && this.lastTurn && this.hasInputTarget) {
      requestAnimationFrame(() => this.inputTarget.scrollIntoView({ block: "nearest" }))
    }
  }

  disconnect() {
    window.clearInterval(this.interval)
    this.subscriptionObserver?.disconnect()
  }

  subscriptionTargetConnected(source) {
    this.subscriptionObserver = new MutationObserver(() => {
      if (source.hasAttribute("connected")) this.recover()
    })
    this.subscriptionObserver.observe(source, { attributeFilter: ["connected"] })
  }

  // Replace each turn with the server's copy unless a broadcast already delivered a newer one.
  async recover() {
    if (this.recovering) return

    this.recovering = true
    try {
      const response = await fetch(window.location.href, { headers: { Accept: "text/html" } })
      if (!response.ok) return

      const snapshot = new DOMParser().parseFromString(await response.text(), "text/html")
      for (const turn of this.element.querySelectorAll("[data-chat-turn]")) {
        const fresh = snapshot.getElementById(turn.id)
        if (fresh && Number(fresh.dataset.chatVersion) > Number(turn.dataset.chatVersion)) turn.replaceWith(fresh)
      }
      for (const node of this.element.querySelectorAll("[data-chat-sync]")) {
        const fresh = snapshot.getElementById(node.id)
        if (fresh && fresh.dataset.chatVersion !== node.dataset.chatVersion) node.replaceWith(fresh)
      }
    } catch {
      // The next poll or a broadcast catches up.
    } finally {
      this.recovering = false
    }
  }

  jumpToComposer(event) {
    if (event.metaKey || event.ctrlKey || event.shiftKey || event.altKey) return
    if (!this.composerMatches(event.currentTarget.hash)) return

    event.preventDefault()
    this.focusComposer()
  }

  composerMatches(hash) {
    return this.hasInputTarget && hash === `#${this.inputTarget.id}`
  }

  focusComposer() {
    if (!this.hasInputTarget) return

    this.inputTarget.focus({ preventScroll: true })
    this.inputTarget.scrollIntoView({ block: "nearest" })
  }

  submitOnEnter(event) {
    if (event.key !== "Enter" || event.shiftKey || event.isComposing) return

    event.preventDefault()
    event.target.form.requestSubmit()
  }

  sent(event) {
    if (event.detail.success && this.hasInputTarget) {
      this.inputTarget.value = ""
      if (this.hasFileStatusTarget) this.fileStatusTarget.textContent = ""
    }
  }

  async loadFile(event) {
    const file = event.target.files?.[0]
    if (!file || !this.hasInputTarget) return

    const isPdf = file.type === "application/pdf" || file.name.toLowerCase().endsWith(".pdf")
    const endpoint = event.target.dataset.extractUrl || "/syllabus_extract"
    try {
      let text, pages = null, truncated = false
      if (isPdf) {
        this.reportFileStatus(`Reading ${file.name}…`)
        const body = new FormData()
        body.append("file", file)
        const token = document.querySelector('meta[name="csrf-token"]')?.content
        const response = await fetch(endpoint, {
          method: "POST",
          headers: { Accept: "application/json", ...(token ? { "X-CSRF-Token": token } : {}) },
          body
        })
        const data = await response.json()
        if (!response.ok) {
          this.reportFileStatus(data.error || `Could not read ${file.name}.`)
          return
        }
        text = (data.text || "").trim()
        pages = data.pages
        truncated = Boolean(data.truncated)
      } else {
        text = (await file.text()).trim()
      }

      if (!text) {
        this.reportFileStatus(`${file.name} is empty.`)
        return
      }
      const max = Number(this.inputTarget.maxLength) || 16000
      const current = this.inputTarget.value.trim()
      const combined = current ? `${current}\n\n${text}` : text
      const trimmed = truncated || combined.length > max
      this.inputTarget.value = combined.length > max ? combined.slice(0, max) : combined
      const pageNote = pages ? ` (${pages} ${pages === 1 ? "page" : "pages"})` : ""
      this.reportFileStatus(trimmed
        ? `Added ${file.name}${pageNote} (trimmed to ${max.toLocaleString()} characters).`
        : `Added ${file.name}${pageNote}.`)
      this.inputTarget.focus()
    } catch {
      this.reportFileStatus(`Could not read ${file.name}.`)
    } finally {
      event.target.value = ""
    }
  }

  reportFileStatus(message) {
    if (this.hasFileStatusTarget) this.fileStatusTarget.textContent = message
  }

  reveal() {
    const latest = this.latestTurnId()
    if (!latest || latest === this.lastTurn) return

    this.lastTurn = latest
    const smooth = !window.matchMedia("(prefers-reduced-motion: reduce)").matches
    document.getElementById(latest)?.scrollIntoView({ block: "start", behavior: smooth ? "smooth" : "auto" })
  }

  latestTurnId() {
    const turns = this.element.querySelectorAll("[data-chat-turn]")
    return turns[turns.length - 1]?.id
  }
}
