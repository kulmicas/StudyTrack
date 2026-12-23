// StudyTrack UI guardrails. Run through script/ui_check, which boots the server and the database.
import { chromium } from "playwright-core"
import { execSync } from "node:child_process"
import { mkdirSync } from "node:fs"
import { join } from "node:path"
import { fileURLToPath } from "node:url"
import { axeProblems, chromiumPath, inspect, underBars } from "./checks.mjs"

const BASE = process.env.UI_CHECK_URL ?? "http://127.0.0.1:3999"
const SEED = process.env.UI_CHECK_SEED ?? "bin/rails runner script/ui/seed.rb owner"
const OUT = process.env.UI_CHECK_OUT ?? fileURLToPath(new URL("../../tmp/ui", import.meta.url))
const VIEWPORTS = [
  { name: "375", width: 375, height: 812, mobile: true },
  { name: "1280", width: 1280, height: 800, mobile: false }
]
const filters = process.argv.slice(2)
const wanted = name => filters.length === 0 || filters.some(word => name.includes(word))

mkdirSync(OUT, { recursive: true })

async function check(page, name, viewport) {
  await page.evaluate(() => document.fonts.ready)
  await page.waitForTimeout(150)
  await page.evaluate(() => window.scrollTo(0, 0))
  const problems = await page.evaluate(inspect, { mobile: viewport.mobile })
  await page.evaluate(() => window.scrollTo(0, 0))
  problems.push(...await page.evaluate(underBars, "top"))
  await page.evaluate(() => window.scrollTo(0, document.documentElement.scrollHeight))
  await page.waitForTimeout(50)
  problems.push(...await page.evaluate(underBars, "bottom"))
  await page.evaluate(() => window.scrollTo(0, 0))

  problems.push(...await axeProblems(page))

  await page.screenshot({ path: join(OUT, `${name}-${viewport.name}.png`), fullPage: true })
  const status = problems.length ? "FAIL" : "ok  "
  console.log(`${status} ${name} @ ${viewport.name}`)
  problems.forEach(problem => console.log(`     ${problem}`))
  return problems.length
}

const browser = await chromium.launch({ executablePath: chromiumPath(), args: ["--font-render-hinting=none"] })
let failures = 0

async function pickModel(page, label, query, modelId, beforeSelect) {
  await page.getByLabel(label, { exact: true }).click()
  const dialog = page.getByRole("dialog", { name: label })
  await dialog.waitFor()
  const search = dialog.getByLabel("Search models")
  await search.fill(query)
  const option = dialog.locator(`[role="option"][data-model-id="${modelId}"]`)
  await option.waitFor()
  if (beforeSelect) await beforeSelect(dialog)
  await option.click()
  await dialog.waitFor({ state: "hidden" })
}

async function inViewports(names, steps) {
  for (const viewport of VIEWPORTS) {
    const context = await browser.newContext({ viewport: { width: viewport.width, height: viewport.height },
      deviceScaleFactor: 2, isMobile: viewport.mobile, hasTouch: viewport.mobile, reducedMotion: "reduce" })
    const page = await context.newPage()
    page.on("pageerror", error => { failures++; console.log(`FAIL js error: ${error.message}`) })
    // Stimulus reports controllers that fail to import (e.g. a bad named export) via console.error only.
    page.on("console", message => {
      if (message.type() === "error" && /Failed to (register|autoload) controller|SyntaxError/.test(message.text())) {
        failures++
        console.log(`FAIL console: ${message.text()}`)
      }
    })
    page.on("response", response => {
      if (response.status() >= 400 && response.request().resourceType() === "document" || response.status() >= 500) {
        failures++
        console.log(`FAIL HTTP ${response.status()} ${response.url()}`)
      }
    })
    await steps(page, async name => {
      if (wanted(name)) failures += await check(page, name, viewport)
    }, viewport)
    await context.close()
  }
}

// Phase 1: no owner yet — the 2-step setup wizard leading into agent-led onboarding.
if (["setup-1", "setup-2", "onboarding-empty", "today-empty"].some(wanted)) {
  await inViewports(["setup"], async (page, run) => {
    execSync(SEED.replace(/owner$/, "empty"))
    await page.goto(`${BASE}/setup`)
    const next = page.getByRole("button", { name: "Continue" })
    await next.waitFor()
    await run("setup-1")
    await next.click()
    const finish = page.getByRole("button", { name: "Finish setup" })
    await finish.waitFor()
    await run("setup-2")
    const provider = page.getByLabel("AI provider", { exact: true })
    await finish.click()
    await provider.waitFor()
    if (!(await provider.evaluate(element => document.activeElement === element))) {
      failures++
      console.log("FAIL setup did not prompt for a provider")
    }
    await provider.selectOption("openai")
    await page.getByLabel("API key", { exact: true }).fill("browser-fixture-key")
    await pickModel(page, "Model", "gpt-6.2-sol", "gpt-6.2-sol")
    await Promise.all([page.waitForURL(`${BASE}/onboarding`), finish.click()])
    await page.getByRole("heading", { name: "What are you studying?" }).waitFor()
    await run("onboarding-empty")
    await page.getByRole("link", { name: "Skip to Today" }).click()
    await page.waitForURL(`${BASE}/`)
    await page.getByRole("link", { name: "Set up with StudyTrack" }).waitFor()
    await run("today-empty")
  })
}

// Phase 2: seeded owner, plan, sessions and a running timer.
const seedState = (state, ...args) => execSync([SEED.replace(/owner$/, state), ...args].join(" "), { encoding: "utf8" })
const seededValue = (output, key) => output.match(new RegExp(`^${key}=(\\d+)$`, "m"))?.[1]

await inViewports([], async (page, run, viewport) => {
  const seed = seedState("owner")
  const seeded = seededValue(seed, "session")
  const seededCourse = seededValue(seed, "course")
  await page.goto(`${BASE}/`)

  await run("today")
  if (wanted("today-tour")) {
    await page.goto(`${BASE}/?tour=1`)
    const tour = page.locator("section[aria-labelledby=welcome-tour-title]")
    await tour.waitFor()
    await tour.getByText("Step 1 of 5").waitFor()
    await run("today-tour")
    await tour.getByRole("button", { name: "Next" }).click()
    await tour.getByText("Step 2 of 5").waitFor()
    await page.goto(`${BASE}/`)
  }
  if (["chat", "chat-assistant-off", "chat-pending"].some(wanted)) {
    if (viewport.mobile) await page.getByRole("button", { name: "Open navigation" }).click()
    await page.getByRole("link", { name: "Ask StudyTrack" }).click()
    await page.getByRole("heading", { name: "Ask StudyTrack" }).waitFor()
    await page.getByRole("link", { name: "Open Settings" }).waitFor()
    await run("chat-assistant-off")

    seedState("assistant_on")
    await page.reload()
    const composer = page.getByRole("textbox", { name: "Message StudyTrack" })
    await composer.waitFor()
    if (await page.locator("[data-chat-turn]").count() !== 0) {
      failures++
      console.log("FAIL Ask StudyTrack sidebar button did not start a fresh conversation")
    }
    await page.goto(`${BASE}/agent_chat`)
    await composer.waitFor()
    const confirmation = page.getByRole("group", { name: "Archive History of Architecture?" })
    await confirmation.waitFor()
    await run("chat")
    await confirmation.getByRole("button", { name: "Archive course" }).click()
    const undo = page.getByRole("button", { name: "Undo: Archive" })
    await undo.waitFor()
    await confirmation.waitFor({ state: "detached" })
    await undo.click()
    await page.getByRole("listitem").filter({ hasText: "Archive" }).getByText("Undone", { exact: true }).waitFor()

    await composer.fill("How much time is left?")
    await composer.press("Shift+Enter")
    await page.waitForFunction(() => document.querySelector('[data-chat-target="input"]')?.value.endsWith("\n"))
    await composer.press("Enter")
    const pending = page.locator("[data-chat-active]").filter({ hasText: "How much time is left?" })
    await pending.waitFor()
    await page.waitForFunction(() => document.querySelector('[data-chat-target="input"]')?.value === "")
    await run("chat-pending")

    // Complete the persisted turn without broadcasting so the page has to recover by polling.
    const turnId = Number((await pending.getAttribute("id")).replace("agent_turn_", ""))
    await page.evaluate(() => { window.__chatRecovery = true })
    seedState("complete_chat_turn", turnId)
    await page.getByText("There are 30 minutes left to study today.").waitFor()
    await pending.waitFor({ state: "detached" })
    if (!(await page.evaluate(() => window.__chatRecovery))) { failures++; console.log("FAIL chat recovery reloaded the page") }
    seedState("clear_check_in")
    await page.goto(`${BASE}/`)
  }
  if (wanted("checkin")) {
    // The form, from Today's self-evaluation card. The demo owner has no AI key: the assistant is off.
    await page.goto(`${BASE}/`)
    await Promise.all([page.waitForURL(`${BASE}/check_in`),
      page.locator("section[aria-labelledby=self-evaluations] a[href='/check_in']").click()])
    await page.locator("form.checkin-form").waitFor()
    await run("checkin-form")
    // Submitting saves the answers and morphs the form into the conversation without a reload.
    await page.locator("form.checkin-form label:has(input[name='check_in[my_rating]'][value='4'])").click()
    await page.getByLabel("How did today go?").fill("Tutorial ran long; the textbook slipped again.")
    await page.evaluate(() => { window.__noReload = true })
    await page.locator("form.checkin-form button[type=submit]").click()
    await page.locator("section[aria-label='Your check-in']").waitFor()
    if (!(await page.evaluate(() => window.__noReload))) { failures++; console.log("FAIL check-in submit reloaded the page") }
    if (!(await page.getByRole("link", { name: "Open Settings" }).isVisible())) { failures++; console.log("FAIL assistant-off state has no Settings link") }
    await run("checkin-assistant-off")
    seedState("clear_check_in")
    seedState("check_in_pending")
    await page.goto(`${BASE}/check_in`)
    await page.locator("[data-chat-active]").waitFor()
    await run("checkin-pending")
    seedState("clear_check_in")
    seedState("checked_in")
    await page.goto(`${BASE}/check_in`)
    await page.getByRole("button", { name: /Undo .*plan/ }).waitFor()
    await run("checkin-reply")

    const composer = page.getByRole("textbox", { name: "Message StudyTrack" })
    const adjust = page.getByRole("link", { name: "Adjust in chat" })
    const draft = "Give Linear Algebra 30 more minutes"
    const turns = await page.locator("[data-chat-turn]").count()
    const activateAdjust = () => viewport.mobile ? adjust.tap() : adjust.press("Enter")
    const waitForFocusedComposer = () => page.waitForFunction(() => {
      const input = document.activeElement
      if (!input?.id.startsWith("check-in-message-")) return false

      const bounds = input.getBoundingClientRect()
      return bounds.top >= 0 && bounds.bottom <= window.innerHeight
    })

    await composer.fill(draft)
    await activateAdjust()
    await waitForFocusedComposer()
    if (page.url() !== `${BASE}/check_in` || await composer.inputValue() !== draft ||
        await page.locator("[data-chat-turn]").count() !== turns) {
      failures++
      console.log("FAIL Adjust in chat changed the check-in, draft, or thread before Send")
    }
    await run("checkin-adjust")

    await page.goto(`${BASE}/agent_chat`)
    await page.locator("details summary").filter({ hasText: /thread/ }).click()
    await page.getByRole("list", { name: "Recent threads" }).getByRole("link", { name: /Check-in/ }).click()
    await activateAdjust()
    await page.waitForURL(url => url.pathname === "/check_in" && url.hash.startsWith("#check-in-message-"))
    await waitForFocusedComposer()
    if (await composer.inputValue() !== "" || await page.locator("[data-chat-turn]").count() !== turns) {
      failures++
      console.log("FAIL Adjust in chat from Ask StudyTrack changed the check-in draft or thread before Send")
    }

    seedState("clear_check_in")
    await page.goto(`${BASE}/`)
  }
  if (wanted("onboarding-ready")) {
    seedState("onboarding_ready")
    await page.goto(`${BASE}/onboarding`)
    await page.getByRole("heading", { name: "You’re set for today" }).waitFor()
    await page.getByRole("button", { name: "Undo plan for today" }).waitFor()
    await run("onboarding-ready")

    // A long paste collapses behind Show all and expands in place.
    const longMessage = page.locator("[data-chat-long-message]")
    if (await longMessage.locator("summary", { hasText: "Show all" }).count() !== 1) {
      failures++
      console.log("FAIL a long onboarding paste is not collapsed")
    }
    await longMessage.locator("summary").click()
    await longMessage.getByText("Problem set 12, due Friday of week 12").waitFor()
    await longMessage.locator("summary").click()

    // A reply with several changes can be undone at once.
    await page.getByText("3 changes saved").click()
    if (!(await page.getByRole("button", { name: "Undo all 3" }).isVisible())) {
      failures++
      console.log("FAIL a reply with several changes has no Undo all")
    }

    // Over the limit the composer says so and doesn't send, instead of cutting the paste.
    const composer = page.getByRole("textbox", { name: "Message StudyTrack" })
    const turnsBefore = await page.locator("[data-chat-turn]").count()
    await composer.fill("Course notes. ".repeat(1200))
    await page.getByText(/characters over the 16,000 limit/).waitFor()
    await run("onboarding-over-limit")
    await composer.press("Enter")
    if (await page.locator("[data-chat-turn]").count() !== turnsBefore || !(await composer.inputValue()).startsWith("Course notes.")) {
      failures++
      console.log("FAIL an over-limit message was sent or cut")
    }
    await composer.fill("")
    seedState("clear_check_in")
    await page.goto(`${BASE}/`)
  }
  if (wanted("replan")) {
    // Assistant off: the dialog offers the manual editor.
    await page.goto(`${BASE}/`)
    await page.getByRole("button", { name: "Re-plan today" }).click()
    await page.locator("#replan-dialog").getByRole("link", { name: /Adjust the rest of today/ }).waitFor()
    await run("today-replan-off")
    seedState("assistant_on")
    await page.goto(`${BASE}/`)
    await page.getByRole("button", { name: "Re-plan today" }).click()
    await page.locator("#replan-dialog").getByText("Time left for study").waitFor()
    await run("today-replan")
    seedState("replanned")
    await page.goto(`${BASE}/agent_chat?view=today`)
    await page.getByRole("button", { name: "Undo plan for today" }).waitFor()
    await page.getByRole("link", { name: "Back to Today" }).first().waitFor()
    await run("replan-result")
    seedState("clear_check_in")
    await page.goto(`${BASE}/`)
  }
  if (wanted("what-now")) {
    seedState("assistant_on")
    await page.goto(`${BASE}/`)
    await page.getByRole("button", { name: "Choose for me" }).click()
    await page.locator("#what-now-dialog").getByRole("heading", { name: "How much time do you have?" }).waitFor()
    await page.locator("#what-now-dialog").getByText("1 h 30").waitFor()
    await run("today-what-now")
    seedState("clear_check_in")
    await page.goto(`${BASE}/`)
  }
  if (wanted("course-intake") || wanted("course-intake-off")) {
    await page.goto(`${BASE}/courses/${seededCourse}`)
    await page.getByRole("link", { name: "Import syllabus" }).click()
    await page.getByRole("link", { name: "Open Settings" }).waitFor()
    await run("course-intake-off")

    seedState("assistant_on")
    await page.reload()
    await page.getByLabel("Syllabus text").fill("Problem Set 4 due next Friday. Complete Q1–Q4.")
    await run("course-intake")
    // A whitespace-only excerpt reaches the parser without making a provider request.
    await page.getByLabel("Syllabus text").fill(" ")
    await page.getByRole("button", { name: "Preview import" }).click()
    await page.locator("turbo-frame#course-intake").getByRole("alert")
      .filter({ hasText: "Paste syllabus or course text first." }).waitFor()
    seedState("clear_check_in")
    await page.goto(`${BASE}/`)
  }
  const pages = [["plan", "/day_plans/" + await page.$eval("time[data-today-date]", t => t.getAttribute("datetime")) + "/edit"],
    ["settings", "/settings"], ["session-edit", `/study_sessions/${seeded}/edit`], ["session-add", "/study_sessions/new"], ["courses", "/courses"], ["course-new", "/courses/new"], ["course-edit", `/courses/${seededCourse}/edit`], ["deadline-new", "/commitments/new"], ["coursework-new", `/courses/${seededCourse}/lists/new`], ["course-show", `/courses/${seededCourse}`], ["progress", "/progress"]]
  for (const [name, path] of pages) {
    if (!wanted(name)) continue
    await page.goto(BASE + path)
    // ECharts loads lazily; give every chart a chance to draw before checking.
    await page.waitForFunction(() => [...document.querySelectorAll("[data-controller~=chart]")]
      .every(chart => chart.querySelector("svg, canvas")), null, { timeout: 10000 }).catch(() => {})
    await run(name)
    if (name === "settings") {
      const provider = page.getByLabel("AI provider", { exact: true })
      await provider.selectOption("openrouter")
      await pickModel(page, "Default model", "deepseek", "deepseek/deepseek-v4-flash", async () => {
        await run("settings-model-picker")
      })
      await pickModel(page, "Fast model", "glm", "z-ai/glm-5.3")
      await pickModel(page, "Course setup model", "claude sonnet", "anthropic/claude-sonnet-5.5")
      await provider.selectOption("openai")
      const remaining = await page.locator('input[data-ai-models-target="modelInput"]').evaluateAll(
        inputs => inputs.map(input => input.value).filter(Boolean)
      )
      if (remaining.length > 0) {
        failures++
        console.log("FAIL changing the provider did not clear previous capability model selections")
      }
    }
    if (name === "settings" && viewport.mobile) {
      const trigger = page.getByRole("button", { name: "Open navigation" })
      const drawer = page.getByRole("dialog", { name: "Navigation" })
      await trigger.press("Enter")
      await drawer.waitFor()
      await page.waitForFunction(() => document.activeElement?.getAttribute("aria-label") === "Close navigation")
      await run("settings-navigation")
      await page.keyboard.press("Escape")
      await drawer.waitFor({ state: "detached" })
      await page.waitForFunction(() => document.activeElement?.getAttribute("aria-label") === "Open navigation")
    }
    if (name === "settings") {
      await page.getByLabel("App name").fill("Study-widget")
      await page.locator("#settings-integrations").getByRole("checkbox", { name: "Start and stop study timers" }).check()
      await page.getByRole("button", { name: "Create token" }).click()
      const secret = page.locator("#new-integration-token")
      await secret.waitFor()
      if (!/^st_[a-zA-Z0-9_-]{43}$/.test(await secret.textContent())) {
        failures++
        console.log("FAIL creating an integration did not reveal a token")
      }
      await page.goto(`${BASE}/settings#settings-integrations`)
      await secret.waitFor({ state: "detached" })
      await page.getByRole("button", { name: "Revoke token for Study-widget" }).click()
      await page.getByText("No integration tokens yet", { exact: true }).waitFor()

      await page.goto(`${BASE}/settings#settings-muse`)
      await page.locator("#settings-muse").getByRole("checkbox", { name: "Change day plans" }).check()
      await page.getByRole("button", { name: "Connect Muse" }).click()
      const museSecret = page.locator("#new-muse-token")
      await museSecret.waitFor()
      if (!/^st_[a-zA-Z0-9_-]{43}$/.test(await museSecret.textContent())) {
        failures++
        console.log("FAIL connecting Muse did not reveal a token")
      }
      if (await page.getByRole("textbox", { name: "Setup prompt for your Muse" }).inputValue().then(text => text.includes("st_"))) {
        failures++
        console.log("FAIL the Muse setup prompt contains a token")
      }
      await page.getByText("Muse is connected").waitFor()
      await page.goto(`${BASE}/settings#settings-muse`)
      await museSecret.waitFor({ state: "detached" })
      page.once("dialog", dialog => dialog.accept())
      await page.getByRole("button", { name: "Revoke your Muse's token" }).click()
      await page.getByRole("button", { name: "Connect Muse" }).waitFor()
    }
  }
  if (wanted("today-evening")) {
    seedState("owner_evening")
    await page.goto(`${BASE}/`)
    await page.getByRole("heading", { name: "How did today go?" }).waitFor()
    await run("today-evening")
    // The whole check-in opens in the banner, and survives the page being redrawn.
    const banner = page.locator("[data-check-in-reminder]")
    const words = banner.getByLabel("What happened, and why?")
    await banner.getByRole("button", { name: "Open check-in" }).click()
    await words.fill("Lab ran long.")
    await banner.locator("label:has(input[value='4'])").click()
    await banner.locator("label:has(input[value='low_energy'])").click()
    await run("today-evening-open")
    await page.reload()
    await words.waitFor()
    if (await words.inputValue() !== "Lab ran long." || !await banner.locator("input[value='4']").isChecked() || !await banner.locator("input[value='low_energy']").isChecked()) {
      failures++
      console.log("FAIL the open check-in lost its answers when the page reloaded")
    }
    await banner.getByRole("button", { name: "Close" }).click()
    await words.waitFor({ state: "hidden" })
    await page.goto(`${BASE}/check_in`)
    if (await page.getByLabel("How did today go?").inputValue() !== "Lab ran long.") {
      failures++
      console.log("FAIL the check-in page did not pick up what was written on Today")
    }
    await page.goto(`${BASE}/`)
    await banner.getByRole("button", { name: "Open check-in" }).click()
    await banner.getByRole("button", { name: /^(Check in and plan tomorrow|Save check-in)$/ }).click()
    await page.locator("section[aria-label='Check-in conversation']").waitFor()
    if (await page.evaluate(() => Object.keys(sessionStorage).some(key => key.startsWith("check-in-")))) {
      failures++
      console.log("FAIL a sent check-in left its draft behind")
    }
    seedState("owner")
  }
  if (wanted("today-grouped")) {
    seedState("grouped_today")
    await page.goto(`${BASE}/`)
    const items = page.getByRole("list", { name: "Textbook sections · Chapter 2" })
    const totals = items.locator("..").locator(".list-facts")
    const first = items.getByRole("checkbox", { name: /Determinants in-text questions/ })
    const second = items.getByRole("checkbox", { name: /Properties of determinants/ })
    await totals.getByText("1 of 2 done").waitFor()
    await run("today-grouped")
    await second.check()
    await totals.getByText("2 of 2 done").waitFor()
    await first.uncheck()
    await totals.getByText("1 of 2 done").waitFor()
    if (await first.isChecked() || !await second.isChecked()) {
      failures++
      console.log("FAIL grouped coursework did not preserve independent completion")
    }
  }
})

await browser.close()
const result = failures ? `${failures} problem(s).` : "All UI checks passed."
console.log(`\n${result} Screenshots in ${OUT}/.`)
process.exit(failures ? 1 : 0)
