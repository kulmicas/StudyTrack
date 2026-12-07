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

  inputTargetConnected(input) {
    requestAnimationFrame(() => this.measure({ target: input }))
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
      this.measure({ target: this.inputTarget })
      if (this.hasFileStatusTarget) this.fileStatusTarget.textContent = ""
    }
  }

  // Grow the box with its content (up to its max height) and say how long a long message is.
  // Over the limit, sending is blocked with a message instead of the browser silently cutting it.
  measure(event) {
    const input = event?.target
    if (!input || !this.inputTargets.includes(input)) return

    input.style.height = "auto"
    input.style.height = `${input.scrollHeight + 2}px`

    const max = Number(input.dataset.maxLength) || 16000
    const length = Array.from(input.value.trim()).length
    const over = length - max
    const message = over > 0
      ? `${over.toLocaleString()} characters over the ${max.toLocaleString()} limit. Send it in two parts, for example one course at a time.`
      : ""
    input.setCustomValidity(message)
    input.toggleAttribute("aria-invalid", over > 0)

    const counter = document.getElementById(input.getAttribute("aria-describedby"))
    if (!counter) return
    const long = length >= max * 0.75
    counter.textContent = over > 0 ? message : long ? `${length.toLocaleString()} / ${max.toLocaleString()} characters` : ""
    counter.classList.toggle("text-destructive-ink", over > 0)
    counter.classList.toggle("text-muted-foreground", over <= 0)
    const hint = input.form?.querySelector("[data-chat-hint]")
    if (hint) hint.hidden = long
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
      const current = this.inputTarget.value.trim()
      this.inputTarget.value = current ? `${current}\n\n${text}` : text
      const pageNote = pages ? ` (${pages} ${pages === 1 ? "page" : "pages"})` : ""
      this.reportFileStatus(truncated
        ? `Added the first part of ${file.name}${pageNote}; the file is longer than StudyTrack reads.`
        : `Added ${file.name}${pageNote}.`)
      this.measure({ target: this.inputTarget })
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
