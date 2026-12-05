import { Controller } from "@hotwired/stimulus"
import Fuse from "fuse.js"

const MAX_RENDERED = 80
const OPENROUTER_ID = /^[a-zA-Z0-9._-]+\/[a-zA-Z0-9._:/-]{1,140}$/
const DIRECT_ID = /^[a-zA-Z0-9._:-]{2,160}$/

export default class extends Controller {
  static targets = [
    "provider", "key", "modelInput", "trigger", "triggerName", "triggerMeta",
    "dialog", "dialogTitle", "search", "meta", "list", "refreshButton", "error"
  ]
  static values = { endpoint: String }

  connect() {
    this.catalogs = new Map()
    this.activeSlot = null
    this.activeIndex = 0
    this.fetchSeq = 0
    this.syncEnabledState()
  }

  providerChanged() {
    const provider = this.providerTarget.value
    for (const input of this.modelInputTargets) {
      input.value = ""
      this.updateTriggerDisplay(input.dataset.slot, "", null)
      this.clearError(input.dataset.slot)
    }
    this.syncEnabledState()
    if (!provider) {
      this.keyTarget.value = ""
      return
    }
    this.loadCatalog(provider, { refresh: false })
  }

  keyChanged() {
    const provider = this.providerTarget.value
    if (!provider || provider === "openrouter") return
    this.catalogs.delete(provider)
  }

  async open(event) {
    const trigger = event.currentTarget
    const provider = this.providerTarget.value
    if (!provider) {
      this.providerTarget.focus()
      return
    }

    this.activeSlot = trigger.dataset.slot
    this.activeIndex = 0
    this.dialogTitleTarget.textContent = trigger.dataset.dialogTitle || "Choose a model"
    this.searchTarget.value = ""
    trigger.setAttribute("aria-expanded", "true")
    if (!this.dialogTarget.open) this.dialogTarget.showModal()
    this.searchTarget.focus()

    if (this.catalogs.has(provider)) {
      this.renderList()
    } else {
      this.renderLoading("Loading models…")
      await this.loadCatalog(provider, { refresh: false })
    }
  }

  close() {
    if (this.dialogTarget.open) this.dialogTarget.close()
  }

  backdropClose(event) {
    if (event.target === this.dialogTarget) this.close()
  }

  handleDialogClose() {
    if (!this.activeSlot) return
    const trigger = this.triggerFor(this.activeSlot)
    if (trigger) {
      trigger.setAttribute("aria-expanded", "false")
      trigger.focus()
    }
    this.activeSlot = null
  }

  async refresh() {
    const provider = this.providerTarget.value
    if (!provider) return
    this.renderLoading("Fetching latest models…")
    await this.loadCatalog(provider, { refresh: true })
    this.searchTarget.focus()
  }

  search() {
    this.activeIndex = 0
    this.renderList()
  }

  navigate(event) {
    const options = Array.from(this.listTarget.querySelectorAll('[role="option"]'))
    if (options.length === 0) return

    if (event.key === "ArrowDown") {
      event.preventDefault()
      this.activeIndex = (this.activeIndex + 1) % options.length
      this.highlightOption(options)
    } else if (event.key === "ArrowUp") {
      event.preventDefault()
      this.activeIndex = (this.activeIndex - 1 + options.length) % options.length
      this.highlightOption(options)
    } else if (event.key === "Enter") {
      event.preventDefault()
      options[this.activeIndex]?.click()
    }
  }

  async loadCatalog(provider, { refresh = false }) {
    const seq = ++this.fetchSeq
    this.refreshButtonTarget.disabled = true
    try {
      const token = document.querySelector('meta[name="csrf-token"]')?.content
      const response = await fetch(this.endpointValue, {
        method: "POST",
        headers: {
          "Content-Type": "application/json",
          "Accept": "application/json",
          ...(token ? { "X-CSRF-Token": token } : {})
        },
        body: JSON.stringify({
          provider,
          api_key: this.keyTarget.value.trim(),
          refresh: refresh ? "1" : "0"
        })
      })
      if (!response.ok) throw new Error(`HTTP ${response.status}`)
      const data = await response.json()
      if (seq !== this.fetchSeq || this.providerTarget.value !== provider) return

      const models = Array.isArray(data.models) ? data.models : []
      const byId = new Map(models.map(model => [model.id, model]))
      const fuse = new Fuse(models, {
        keys: [
          { name: "name", weight: 0.6 },
          { name: "id", weight: 0.4 }
        ],
        threshold: 0.35,
        ignoreLocation: true
      })
      this.catalogs.set(provider, { source: data.source || "catalog", models, byId, fuse })
      this.enrichSelectedTriggers(byId)
      if (this.dialogTarget.open && this.activeSlot) this.renderList()
    } catch {
      if (seq === this.fetchSeq && this.dialogTarget.open) {
        this.metaTarget.textContent = "Could not load model list — type a model ID directly."
        this.renderList()
      }
    } finally {
      if (seq === this.fetchSeq) this.refreshButtonTarget.disabled = false
    }
  }

  renderLoading(message) {
    this.metaTarget.textContent = message
    this.listTarget.replaceChildren()
    const note = document.createElement("p")
    note.className = "px-3 py-6 text-center text-sm text-muted-foreground"
    note.textContent = message
    this.listTarget.appendChild(note)
  }

  renderList() {
    const provider = this.providerTarget.value
    const catalog = this.catalogs.get(provider)
    const query = this.searchTarget.value.trim()
    const trigger = this.triggerFor(this.activeSlot)
    const input = this.inputFor(this.activeSlot)
    const selectedId = input?.value || ""
    const allowBlank = trigger?.dataset.allowBlank === "true"
    const blankLabel = trigger?.dataset.blankLabel || "Use default model"

    this.listTarget.replaceChildren()

    let matches = []
    if (catalog) {
      if (query) {
        matches = catalog.fuse.search(query, { limit: MAX_RENDERED }).map(result => result.item)
      } else {
        matches = catalog.models.slice(0, MAX_RENDERED)
      }
      const sourceLabel = catalog.source === "live" ? "Live" : "Catalogue"
      const total = catalog.models.length
      if (query) {
        this.metaTarget.textContent = `${matches.length} match${matches.length === 1 ? "" : "es"} of ${total} · ${sourceLabel}`
      } else {
        this.metaTarget.textContent = `${total} model${total === 1 ? "" : "s"} · ${sourceLabel}`
      }
    }

    const fragment = document.createDocumentFragment()

    if (allowBlank && !query) {
      fragment.appendChild(this.buildOption({
        id: "",
        name: blankLabel,
        subtitle: "Inherit the Default model",
        selected: selectedId === "",
        onSelect: () => this.selectModel("", null)
      }))
    }

    for (const model of matches) {
      fragment.appendChild(this.buildModelOption(model, model.id === selectedId))
    }

    const exactMatch = catalog?.byId.has(query)
    if (query && !exactMatch && this.validModelId(provider, query)) {
      fragment.appendChild(this.buildOption({
        id: query,
        name: `Use custom ID: ${query}`,
        subtitle: "Verified with the provider when you save",
        selected: selectedId === query,
        onSelect: () => this.selectModel(query, { id: query, name: query })
      }))
    }

    if (fragment.childElementCount === 0) {
      const empty = document.createElement("p")
      empty.className = "px-3 py-6 text-center text-sm text-muted-foreground"
      empty.textContent = query ? "No matching models. Try a different name or paste an exact model ID." : "No models available for this provider."
      this.listTarget.appendChild(empty)
      return
    }

    this.listTarget.appendChild(fragment)
    const options = Array.from(this.listTarget.querySelectorAll('[role="option"]'))
    this.activeIndex = Math.min(this.activeIndex, options.length - 1)
    this.highlightOption(options, false)
  }

  buildModelOption(model, selected) {
    const button = document.createElement("button")
    button.type = "button"
    button.role = "option"
    button.dataset.modelId = model.id
    button.setAttribute("aria-selected", selected ? "true" : "false")
    button.className = "flex min-h-11 w-full flex-col gap-1 rounded-lg px-3 py-2 text-left transition-colors duration-fast hover:bg-accent focus-visible:outline-2 focus-visible:outline-ring"
    button.addEventListener("click", () => this.selectModel(model.id, model))

    const top = document.createElement("div")
    top.className = "flex w-full items-baseline justify-between gap-2"

    const nameWrap = document.createElement("span")
    nameWrap.className = "min-w-0 truncate text-sm font-medium text-foreground"
    nameWrap.textContent = selected ? `✓ ${model.name}` : model.name
    top.appendChild(nameWrap)

    const priceText = this.formatPrice(model)
    if (priceText) {
      const price = document.createElement("span")
      price.className = "shrink-0 text-xs tabular-nums text-muted-foreground"
      price.textContent = priceText
      top.appendChild(price)
    }

    const bottom = document.createElement("div")
    bottom.className = "flex w-full flex-wrap items-center gap-1.5"

    const idSpan = document.createElement("span")
    idSpan.className = "min-w-0 truncate font-mono text-xs text-muted-foreground"
    idSpan.textContent = model.id
    bottom.appendChild(idSpan)

    const ctx = this.formatContext(model.context_window)
    if (ctx) bottom.appendChild(this.pill(ctx, "bg-muted text-muted-foreground"))
    if (model.suggested) bottom.appendChild(this.pill("Suggested", "bg-course-3-soft text-course-3-ink"))
    if (model.reasoning) bottom.appendChild(this.pill("Reasoning", "bg-muted text-muted-foreground"))
    if (model.tool_calling === false) bottom.appendChild(this.pill("No tools", "bg-course-4-soft text-course-4-ink"))

    button.append(top, bottom)
    return button
  }

  buildOption({ id, name, subtitle, selected, onSelect }) {
    const button = document.createElement("button")
    button.type = "button"
    button.role = "option"
    button.dataset.modelId = id
    button.setAttribute("aria-selected", selected ? "true" : "false")
    button.className = "flex min-h-11 w-full flex-col gap-0.5 rounded-lg px-3 py-2 text-left transition-colors duration-fast hover:bg-accent focus-visible:outline-2 focus-visible:outline-ring"
    button.addEventListener("click", onSelect)

    const title = document.createElement("span")
    title.className = "truncate text-sm font-medium text-foreground"
    title.textContent = selected ? `✓ ${name}` : name

    const desc = document.createElement("span")
    desc.className = "truncate text-xs text-muted-foreground"
    desc.textContent = subtitle

    button.append(title, desc)
    return button
  }

  pill(text, toneClass) {
    const span = document.createElement("span")
    span.className = `inline-flex shrink-0 items-center rounded px-1.5 py-0.5 text-[11px] font-medium tabular-nums ${toneClass}`
    span.textContent = text
    return span
  }

  highlightOption(options, scroll = true) {
    options.forEach((option, index) => {
      const active = index === this.activeIndex
      option.classList.toggle("bg-accent", active)
      if (active && scroll) option.scrollIntoView({ block: "nearest" })
    })
  }

  selectModel(modelId, entry) {
    const slot = this.activeSlot
    const input = this.inputFor(slot)
    if (input) input.value = modelId
    this.updateTriggerDisplay(slot, modelId, entry)
    this.clearError(slot)
    this.close()
  }

  updateTriggerDisplay(slot, modelId, entry) {
    const trigger = this.triggerFor(slot)
    const nameEl = this.triggerNameTargets.find(el => el.dataset.slot === slot)
    const metaEl = this.triggerMetaTargets.find(el => el.dataset.slot === slot)
    const wrapper = this.element.querySelector(`[data-ai-models-slot="${slot}"]`)
    if (wrapper) wrapper.dataset.aiModelsEmpty = modelId ? "false" : "true"

    if (!nameEl || !metaEl || !trigger) return
    if (!modelId) {
      nameEl.textContent = trigger.dataset.blankLabel || "Choose a model"
      nameEl.className = "block truncate text-muted-foreground"
      metaEl.textContent = ""
      metaEl.classList.add("hidden")
      return
    }

    nameEl.textContent = entry?.name || modelId
    nameEl.className = "block truncate font-medium text-foreground"
    const parts = [modelId]
    const ctx = this.formatContext(entry?.context_window)
    if (ctx) parts.push(ctx)
    const price = this.formatPrice(entry)
    if (price) parts.push(`${price} per 1M`)
    metaEl.textContent = parts.join(" · ")
    metaEl.classList.remove("hidden")
  }

  enrichSelectedTriggers(byId) {
    for (const input of this.modelInputTargets) {
      if (!input.value) continue
      const entry = byId.get(input.value)
      if (entry) this.updateTriggerDisplay(input.dataset.slot, input.value, entry)
    }
  }

  syncEnabledState() {
    const hasProvider = Boolean(this.providerTarget.value)
    this.keyTarget.disabled = !hasProvider
    for (const trigger of this.triggerTargets) {
      trigger.disabled = !hasProvider
    }
  }

  clearError(slot) {
    const err = this.errorTargets.find(el => el.dataset.slot === slot)
    if (err) {
      err.textContent = ""
      err.hidden = true
    }
  }

  validModelId(provider, value) {
    return provider === "openrouter" ? OPENROUTER_ID.test(value) : DIRECT_ID.test(value)
  }

  formatContext(tokens) {
    const num = Number(tokens)
    if (!num || num <= 0) return null
    if (num >= 1_000_000) return `${(num / 1_000_000).toFixed(1).replace(/\.0$/, "")}M ctx`
    if (num >= 1_000) return `${Math.round(num / 1_000)}k ctx`
    return `${num} ctx`
  }

  formatPrice(model) {
    if (!model || model.input_per_million == null || model.output_per_million == null) return null
    if (model.input_per_million === 0 && model.output_per_million === 0) return "Free"
    return `${this.formatRate(model.input_per_million)} / ${this.formatRate(model.output_per_million)}`
  }

  formatRate(rate) {
    const value = Number(rate)
    if (value === 0) return "$0"
    if (value < 0.01) return `$${value.toFixed(3).replace(/0+$/, "")}`
    if (value < 10) return `$${value.toFixed(2).replace(/\.00$/, "")}`
    return `$${value.toFixed(1).replace(/\.0$/, "")}`
  }

  inputFor(slot) {
    return this.modelInputTargets.find(el => el.dataset.slot === slot)
  }

  triggerFor(slot) {
    return this.triggerTargets.find(el => el.dataset.slot === slot)
  }
}
