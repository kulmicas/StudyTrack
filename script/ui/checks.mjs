// Browser checks for StudyTrack pages.
// inspect() and underBars() run inside the browser via page.evaluate, so they must stay self-contained.
import { existsSync } from "node:fs"
import { createRequire } from "node:module"

const require = createRequire(import.meta.url)
export const AXE = require.resolve("axe-core/axe.min.js")

// Serious/critical axe-core violations, optionally limited to one element.
export async function axeProblems(page, scope = null) {
  await page.addScriptTag({ path: AXE })
  return page.evaluate(async scope => {
    const context = scope ? document.querySelector(scope) : document
    const result = await window.axe.run(context, { resultTypes: ["violations"] })
    return result.violations.filter(v => ["serious", "critical"].includes(v.impact))
      .map(v => `axe ${v.impact} ${v.id}: ${v.help} — ${v.nodes.slice(0, 3).map(n => n.target.join(" ")).join(", ")}`)
  }, scope)
}

export function chromiumPath() {
  const candidates = [process.env.CHROMIUM_PATH, "/usr/bin/chromium", "/usr/bin/chromium-browser", "/usr/bin/google-chrome",
    "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"]
  return candidates.find(path => path && existsSync(path))
}

// Runs inside the page. Returns a list of human-readable problems.
export function inspect({ mobile, scope = null }) {
  const root = scope ? document.querySelector(scope) : document.body
  if (!root) return [`nothing matches ${scope}`]
  const problems = []
  const describe = el => {
    const label = el.getAttribute("aria-label") || el.textContent.trim().replace(/\s+/g, " ").slice(0, 40)
    const cls = typeof el.className === "string" && el.className ? "." + el.className.trim().split(/\s+/).join(".") : ""
    return `<${el.tagName.toLowerCase()}${cls}>${label ? ` "${label}"` : ""}`
  }
  const visible = el => el.checkVisibility({ opacityProperty: true, visibilityProperty: true }) &&
    el.getBoundingClientRect().width > 1 && el.getBoundingClientRect().height > 1
  const layerOf = el => {
    for (let node = el; node; node = node.parentElement) {
      if (getComputedStyle(node).position === "fixed") return node
    }
    return document.documentElement
  }

  // 1. Horizontal scroll (a scoped element must keep its content inside its own width instead)
  if (scope) {
    const box = root.getBoundingClientRect()
    for (const el of root.querySelectorAll("*")) {
      if (!visible(el) || el.closest("svg")) continue
      const rect = el.getBoundingClientRect()
      const over = Math.max(rect.right - box.right, box.left - rect.left)
      if (over > 1) { problems.push(`${describe(el)} sticks out of ${scope} by ${Math.round(over)}px`); break }
    }
  } else {
    const overflowX = document.documentElement.scrollWidth - document.documentElement.clientWidth
    if (overflowX > 0) problems.push(`page scrolls horizontally by ${overflowX}px`)
  }

  // 1b. The desktop sidebar column spans the whole page, however long.
  const side = scope ? null : document.querySelector("[data-shell-sidebar], .shell__side")
  if (side && visible(side)) {
    const bottom = side.getBoundingClientRect().bottom + window.scrollY
    const page = document.documentElement.scrollHeight
    if (page - bottom > 1) problems.push(`sidebar ends ${Math.round(page - bottom)}px before the page does`)
  }

  // 2. Overlapping interactive elements (within the same layer; fixed overlays are their own layer)
  const interactive = [...root.querySelectorAll(
    "a[href], button, input:not([type=hidden]), select, textarea, summary, [role=button], label.tick"
  )].filter(visible)
  // The visible part of an element: its box clipped by every scrolling/clipping ancestor.
  const visibleRect = el => {
    let { left, top, right, bottom } = el.getBoundingClientRect()
    for (let node = el.parentElement; node && node !== document.documentElement; node = node.parentElement) {
      const style = getComputedStyle(node)
      if (style.overflowX === "visible" && style.overflowY === "visible") continue
      const clip = node.getBoundingClientRect()
      left = Math.max(left, clip.left); top = Math.max(top, clip.top)
      right = Math.min(right, clip.right); bottom = Math.min(bottom, clip.bottom)
    }
    return { left, top, right, bottom, width: right - left, height: bottom - top }
  }
  const rects = interactive.map(el => ({ el, rect: visibleRect(el), layer: layerOf(el) }))
    .filter(({ rect }) => rect.width > 1 && rect.height > 1)
  for (let i = 0; i < rects.length; i++) {
    for (let j = i + 1; j < rects.length; j++) {
      const a = rects[i], b = rects[j]
      if (a.layer !== b.layer || a.el.contains(b.el) || b.el.contains(a.el)) continue
      const x = Math.min(a.rect.right, b.rect.right) - Math.max(a.rect.left, b.rect.left)
      const y = Math.min(a.rect.bottom, b.rect.bottom) - Math.max(a.rect.top, b.rect.top)
      if (x > 1 && y > 1) problems.push(`overlap ${Math.round(x)}×${Math.round(y)}px: ${describe(a.el)} and ${describe(b.el)}`)
    }
  }

  // 3. Text overflowing its container (intentional ellipsis is fine)
  const walker = document.createTreeWalker(root, NodeFilter.SHOW_TEXT)
  const seen = new Set()
  for (let node = walker.nextNode(); node; node = walker.nextNode()) {
    if (!node.textContent.trim()) continue
    const el = node.parentElement
    if (!el || seen.has(el) || !visible(el) || el.closest("svg, script, style, .visually-hidden, option")) continue
    seen.add(el)
    const style = getComputedStyle(el)
    if (style.textOverflow === "ellipsis" || el.closest("[style*='text-overflow']")) continue
    const box = el.getBoundingClientRect()
    const range = document.createRange()
    range.selectNodeContents(node)
    for (const rect of range.getClientRects()) {
      if (rect.right > box.right + 1 || rect.left < box.left - 1) {
        problems.push(`text overflows ${describe(el)} by ${Math.round(Math.max(rect.right - box.right, box.left - rect.left))}px`)
        break
      }
    }
  }
  // Clipped content inside overflow:hidden boxes without ellipsis.
  for (const el of root.querySelectorAll("*")) {
    if (!visible(el) || el.closest("svg, .visually-hidden") || el.matches("progress, svg, input, select, textarea")) continue
    const style = getComputedStyle(el)
    const clipsX = style.overflowX === "hidden" || style.overflowX === "clip"
    const clipsY = style.overflowY === "hidden" || style.overflowY === "clip"
    if (clipsX && style.textOverflow !== "ellipsis" && el.scrollWidth > el.clientWidth + 1) {
      problems.push(`content clipped in ${describe(el)} (${el.scrollWidth} > ${el.clientWidth})`)
    }
    // Text cut off vertically (e.g. a label taller than a short block). Images and charts may crop.
    if (clipsY && el.scrollHeight > el.clientHeight + 1 && el.innerText.trim() && !el.querySelector("img, canvas, [data-controller~=chart]")) {
      problems.push(`text clipped vertically in ${describe(el)} (${el.scrollHeight} > ${el.clientHeight})`)
    }
  }

  // 4. Tap targets: 44px on phones, 24px (WCAG 2.2 AA) on desktop. Inline links in prose are exempt.
  const min = mobile ? 44 : 24
  for (const { el } of rects) {
    const rect = el.getBoundingClientRect() // the whole target, even if scrolled partly out of view
    if (el.matches("a") && getComputedStyle(el).display === "inline") continue
    if (el.closest("label.tick") && !el.matches("label.tick")) continue
    if (Math.round(rect.width) < min - 0.5 || Math.round(rect.height) < min - 0.5) {
      problems.push(`tap target ${Math.round(rect.width)}×${Math.round(rect.height)}px < ${min}px: ${describe(el)}`)
    }
  }

  return problems
}

// Runs inside the page. Finds content drawn underneath fixed/sticky bars (top bars checked at
// scroll 0, bottom bars at the end of the page, where content must clear them). Overlays that
// cover most of the screen (drawer, sidebar) and click-through layers (toaster) are not bars.
export function underBars(edge) {
  const problems = []
  const vw = window.innerWidth, vh = window.innerHeight
  const visible = el => el.checkVisibility({ opacityProperty: true, visibilityProperty: true })
  const describe = el => `<${el.tagName.toLowerCase()}${el.className && typeof el.className === "string" ? "." + el.className.trim().split(/\s+/).join(".") : ""}>`
  const bars = [...document.querySelectorAll("body *")].filter(el => {
    const style = getComputedStyle(el)
    if (!["fixed", "sticky"].includes(style.position) || style.pointerEvents === "none" || !visible(el)) return false
    // A modal dialog is not a bar: the page behind it is inert while it is open.
    if (el.closest("dialog")) return false
    const rect = el.getBoundingClientRect()
    if (rect.height > vh / 2 || rect.width < vw * 0.8 || rect.height < 1) return false
    const center = rect.top + rect.height / 2
    return edge === "top" ? center < vh / 2 : center >= vh / 2
  })
  const leaves = [...document.querySelectorAll("body *")].filter(el =>
    visible(el) && !el.closest("svg, .visually-hidden") &&
    (el.matches("a[href], button, input:not([type=hidden]), select, textarea, summary, img, svg, progress") ||
     [...el.childNodes].some(node => node.nodeType === 3 && node.textContent.trim())))
  for (const bar of bars) {
    const b = bar.getBoundingClientRect()
    for (const el of leaves) {
      if (bar.contains(el) || el.contains(bar)) continue
      const r = el.getBoundingClientRect()
      if (r.width < 1 || r.height < 1) continue
      const x = Math.min(r.right, b.right) - Math.max(r.left, b.left)
      const y = Math.min(r.bottom, b.bottom) - Math.max(r.top, b.top)
      if (x <= 1 || y <= 1) continue
      // Only a problem when the bar really paints on top at that spot.
      const hit = document.elementFromPoint(Math.max(r.left, b.left) + x / 2, Math.max(r.top, b.top) + y / 2)
      if (hit && bar.contains(hit)) problems.push(`${describe(el)} "${el.textContent.trim().slice(0, 30)}" is under ${edge} bar ${describe(bar)}`)
    }
  }
  return problems
}

