// Screenfuls: every state as a sequence of real-viewport screenshots, top to bottom, so a reviewer
// sees the whole page the way a person scrolls it (never one tall image, never only the first screen).
//
// For each state at 1440×900, 1024×768 and 390×844 (deviceScaleFactor 2) it scrolls in steps of
// (viewport height − 80 px) and saves tmp/ui/screens/<state>-<width>-01.png, -02.png, … until the
// bottom. The 80 px overlap keeps content that slid under the sticky top bar visible on the next
// frame; the last frame is clipped to what the previous one didn't show. A state with a modal dialog
// open is one frame. The folder is wiped first.
//
// Run it through script/ui_screens, which boots the app on a throwaway seeded database:
//   script/ui_screens                     # every state
//   script/ui_screens checkin-reply today  # states whose name contains one of the words
// States: today, today-empty, today-grouped, onboarding-empty, onboarding-ready, onboarding-over-limit, checkin-form,
// checkin-form-graded, checkin-pending, checkin-reply, checkin-assistant-off, checkin-adjust, chat,
// replan-dialog-off, replan-dialog, replan-result, plan-edit, plan-edit-error, session-edit,
// session-edit-error, session-add, session-edit-long, today-forgotten-timer, courses, course-new, course-edit, course-show, deadline-new, deadline-edit, coursework-new, coursework-edit, today-evening, today-evening-open, review-evening, course-intake, course-intake-off, review, settings,
// settings-models, settings-integrations, settings-muse, settings-integrations-error, setup-1, setup-2.
// Add a state to STATES below (name, seed state, steps).
import { chromium } from "playwright-core"
import { execSync } from "node:child_process"
import { mkdirSync, rmSync } from "node:fs"
import { chromiumPath } from "./checks.mjs"

const BASE = process.env.UI_CHECK_URL ?? "http://127.0.0.1:3997"
const SEED = process.env.UI_CHECK_SEED ?? "bin/rails runner script/ui/seed.rb owner"
const OUT = new URL("../../tmp/ui/screens/", import.meta.url).pathname
const OVERLAP = 80
const VIEWPORTS = [[1440, 900], [1024, 768], [390, 844]]
const filters = process.argv.slice(2)
const wanted = name => filters.length === 0 || filters.some(word => name.includes(word))
const seed = state => execSync(SEED.replace(/owner$/, state), { stdio: "ignore" })

async function openPlanEdit(page) {
  await page.goto(`${BASE}/`)
  const date = await page.locator("time[data-today-date]").getAttribute("datetime")
  await page.goto(`${BASE}/day_plans/${date}/edit`)
  await page.getByRole("heading", { name: /^Plan for / }).waitFor()
}

async function openSessionEdit(page) {
  if (!seededSession) throw new Error("UI seed did not report a completed session")
  await page.goto(`${BASE}/study_sessions/${seededSession}/edit`)
  await page.getByRole("heading", { name: "Edit study session" }).waitFor()
}

async function openCourse(page, suffix = "") {
  if (!seededCourse) throw new Error("UI seed did not report a course")
  await page.goto(`${BASE}/courses/${seededCourse}${suffix}`)
}

async function openSetupStep(page, step) {
  await page.goto(`${BASE}/setup`)
  const next = page.getByRole("button", { name: "Continue" })
  await next.waitFor()
  if (step === 1) return

  await next.click()
  await page.getByRole("button", { name: "Finish setup" }).waitFor()
}

// Name, seed state, and steps.
const STATES = [
  ["setup-1", "empty", page => openSetupStep(page, 1)],
  ["setup-2", "empty", page => openSetupStep(page, 2)],
  ["onboarding-empty", "empty_owner", async page => {
    await page.goto(`${BASE}/onboarding`)
    await page.getByRole("heading", { name: "What are you studying?" }).waitFor()
  }],
  ["today-empty", "empty_owner", async page => {
    await page.goto(`${BASE}/`)
    await page.getByRole("link", { name: "Set up with StudyTrack" }).waitFor()
  }],
  ["today", "clear_check_in", page => page.goto(`${BASE}/`)],
  ["today-tour", "clear_check_in", async page => {
    await page.goto(`${BASE}/?tour=1`)
    await page.locator("section[aria-labelledby=welcome-tour-title]").waitFor()
  }],
  ["onboarding-ready", "onboarding_ready", async page => {
    await page.goto(`${BASE}/onboarding`)
    await page.getByRole("heading", { name: "You’re set for today" }).waitFor()
  }],
  ["onboarding-over-limit", "onboarding_ready", async page => {
    await page.goto(`${BASE}/onboarding`)
    await page.getByRole("textbox", { name: "Message StudyTrack" }).fill("Course notes. ".repeat(1200))
    await page.getByText(/characters over the 16,000 limit/).waitFor()
  }],
  ["review", "clear_check_in", page => page.goto(`${BASE}/progress`)],
  ["settings", "clear_check_in", page => page.goto(`${BASE}/settings`)],
  ["settings-integrations", "integration_settings", async page => {
    await page.goto(`${BASE}/settings#settings-integrations`)
    await page.getByLabel("App name").fill("Study-widget")
    await page.locator("#settings-integrations").getByRole("checkbox", { name: "Start and stop study timers" }).check()
    await page.getByRole("button", { name: "Create token" }).click()
    const secret = page.locator("#new-integration-token")
    await secret.waitFor()
    await page.getByRole("button", { name: "Revoke token for Study-widget" }).waitFor()
    await page.getByText("upcoming-coursework", { exact: true }).click()
    await page.getByText(/Problem set 4 is due Friday/).waitFor()
    // Keep the issued token out of the review screenshots.
    await secret.evaluate(element => { element.textContent = "st_example0000000000000000000000000000000000000" })
  }],
  ["settings-muse", "integration_settings", async page => {
    await page.goto(`${BASE}/settings#settings-muse`)
    await page.locator("#settings-muse").getByRole("checkbox", { name: "Start and stop study timers" }).check()
    await page.getByRole("button", { name: "Connect Muse" }).click()
    const secret = page.locator("#new-muse-token")
    await secret.waitFor()
    await secret.evaluate(element => { element.textContent = "st_example0000000000000000000000000000000000000" })
    await page.locator("#settings-muse").scrollIntoViewIfNeeded()
  }],
  ["settings-integrations-error", "integration_settings", async page => {
    await page.goto(`${BASE}/settings#settings-integrations`)
    const name = page.getByLabel("App name")
    await name.fill("A name with spaces")
    if (await name.evaluate(element => element.checkValidity())) throw new Error("App name should reject spaces")
    await name.fill("Course-import")
    await page.getByRole("button", { name: "Create token" }).click()
    await page.getByRole("alert").filter({ hasText: "Name has already been taken" }).waitFor()
  }],
  ["settings-models", "assistant_on", async page => {
    await page.goto(`${BASE}/settings`)
    await page.getByLabel("Default model", { exact: true }).click()
    const dialog = page.getByRole("dialog", { name: "Default model" })
    await dialog.waitFor()
    await dialog.getByLabel("Search models").fill("deepseek")
    await dialog.locator('[role="option"][data-model-id="deepseek/deepseek-v4-flash"]').waitFor()
  }],
  ["today-grouped", "grouped_today", async page => {
    await page.goto(`${BASE}/`)
    await page.getByRole("list", { name: "Textbook sections · Chapter 2" }).waitFor()
  }],
  ["courses", "clear_check_in", async page => {
    await page.goto(`${BASE}/courses`)
    await page.getByRole("heading", { name: "Deadlines ahead" }).waitFor()
  }],
  ["course-new", "clear_check_in", page => page.goto(`${BASE}/courses/new`)],
  ["course-edit", "clear_check_in", page => openCourse(page, "/edit")],
  ["deadline-new", "clear_check_in", page => page.goto(`${BASE}/commitments/new`)],
  ["deadline-edit", "clear_check_in", async page => {
    await openCourse(page)
    await page.getByRole("link", { name: "Edit Midterm" }).click()
    await page.getByRole("heading", { name: "Edit deadline" }).waitFor()
  }],
  ["coursework-new", "clear_check_in", page => openCourse(page, "/lists/new")],
  ["coursework-edit", "clear_check_in", async page => {
    await openCourse(page)
    await page.getByRole("link", { name: "Edit Textbook sections" }).click()
    await page.getByRole("heading", { name: "On this list" }).waitFor()
  }],
  ["today-evening", "owner_evening", async page => {
    await page.goto(`${BASE}/`)
    await page.getByRole("heading", { name: "How did today go?" }).waitFor()
  }],
  ["today-evening-open", "owner_evening", async page => {
    await page.goto(`${BASE}/`)
    await page.locator("[data-check-in-reminder] label:has(input[value='4'])").click()
    await page.locator("[data-check-in-reminder]").getByLabel("What happened, and why?").fill("Lab ran long, then a good hour of algebra.")
  }],
  ["review-evening", "owner_evening", async page => {
    await page.goto(`${BASE}/progress`)
    await page.getByRole("link", { name: "Check in", exact: true }).waitFor()
  }],
  ["course-show", "clear_check_in", async page => {
    await openCourse(page)
    await page.getByRole("heading", { name: "Coursework" }).waitFor()
  }],
  ["course-intake", "assistant_on", async page => {
    await openCourse(page, "/intake")
    await page.getByLabel("Syllabus text").waitFor()
  }],
  ["course-intake-off", "clear_check_in", async page => {
    await openCourse(page, "/intake")
    await page.getByRole("link", { name: "Open Settings" }).waitFor()
  }],
  ["checkin-form", "clear_check_in", page => page.goto(`${BASE}/check_in`)],
  // Picked with the keyboard, so the focused tile shows its word as a tooltip.
  ["checkin-form-graded", "clear_check_in", async page => {
    await page.goto(`${BASE}/check_in`)
    await page.getByLabel("How did today go?").fill("Tutorial ran long; the textbook slipped again.")
    await page.locator("input[name='check_in[my_rating]'][value='3']").focus()
    await page.keyboard.press("ArrowRight")
  }],
  ["checkin-assistant-off", "clear_check_in", async page => {
    await page.goto(`${BASE}/check_in`)
    await page.locator("form.checkin-form label:has(input[name='check_in[my_rating]'][value='4'])").click()
    await page.getByLabel("How did today go?").fill("Tutorial ran long; the textbook slipped again.")
    await page.locator("form.checkin-form button[type=submit]").click()
    await page.locator("section[aria-label='Your check-in']").waitFor()
  }],
  ["checkin-pending", "check_in_pending", async page => {
    await page.goto(`${BASE}/check_in`)
    await page.locator("[data-chat-active]").waitFor()
  }],
  ["checkin-reply", "checked_in", async page => {
    await page.goto(`${BASE}/check_in`)
    await page.getByRole("button", { name: /Undo plan/ }).waitFor()
  }],
  ["checkin-adjust", "checked_in", async page => {
    await page.goto(`${BASE}/check_in`)
    const composer = page.getByRole("textbox", { name: "Message StudyTrack" })
    await composer.fill("Give Linear Algebra 30 more minutes")
    await page.getByRole("link", { name: "Adjust in chat" }).press("Enter")
    const input = await composer.elementHandle()
    await page.waitForFunction(element => document.activeElement === element, input)
  }],
  ["replan-dialog-off", "clear_check_in", async page => {
    await page.goto(`${BASE}/`)
    await page.getByRole("button", { name: "Re-plan today" }).click()
    await page.locator("#replan-dialog").getByRole("link", { name: /Adjust the rest of today/ }).waitFor()
  }],
  ["replan-dialog", "assistant_on", async page => {
    await page.goto(`${BASE}/`)
    await page.getByRole("button", { name: "Re-plan today" }).click()
    await page.locator("#replan-dialog label:has(#replan_reasons_low_energy)").click()
    await page.getByLabel("What changed, in your words").fill("Long lab, I’m tired.")
    await page.mouse.move(0, 0)
  }],
  ["replan-result", "replanned", async page => {
    await page.goto(`${BASE}/agent_chat?view=today`)
    await page.getByRole("button", { name: "Undo plan for today" }).waitFor()
    await page.locator("[data-chat-turn]").last().scrollIntoViewIfNeeded()
  }],
  ["chat", "checked_in", async page => {
    await page.goto(`${BASE}/agent_chat`)
    await page.getByRole("textbox", { name: "Message StudyTrack" }).waitFor()
  }],
  ["plan-edit", "clear_check_in", openPlanEdit],
  ["plan-edit-error", "clear_check_in", async page => {
    await openPlanEdit(page)
    const course = page.locator("fieldset").filter({ has: page.locator("input[type=number][value]:not([value=''])") }).first()
    const minutes = course.getByLabel("Target minutes", { exact: true })
    await minutes.evaluate(input => input.removeAttribute("max"))
    await minutes.fill("1441")
    await page.getByRole("button", { name: "Save changes" }).click()
    await page.getByRole("alert").getByText(/Minutes/).waitFor()
  }],
  ["session-edit", "clear_check_in", openSessionEdit],
  ["session-edit-error", "clear_check_in", async page => {
    await openSessionEdit(page)
    const startedAt = await page.getByLabel("Start time").inputValue()
    await page.getByLabel("End time").fill(startedAt)
    await page.getByRole("button", { name: "Save session" }).click()
    await page.getByRole("alert").getByText(/must be after the start/).waitFor()
  }],
  ["session-add", "clear_check_in", async page => {
    await page.goto(`${BASE}/`)
    await page.getByRole("link", { name: "Add a session" }).click()
    await page.getByRole("heading", { name: "Add a study session" }).waitFor()
  }],
  ["today-forgotten-timer", "forgotten_timer", async page => {
    await page.goto(`${BASE}/`)
    await page.getByText(/timer has run for 9 h/).waitFor()
  }],
  ["session-edit-long", "forgotten_timer", async page => {
    await page.goto(`${BASE}/`)
    await page.locator("form[action^='/timers/'] button").first().click()
    await page.getByText(/This session is 9 h long/).waitFor()
  }]
]

async function screenfuls(page, name, width, height) {
  await page.evaluate(() => document.fonts.ready)
  // Charts load lazily; let them draw.
  await page.waitForFunction(() => [...document.querySelectorAll("[data-controller~=chart]")]
    .every(chart => chart.querySelector("svg, canvas")), null, { timeout: 10000 }).catch(() => {})
  await page.waitForTimeout(300)
  // With a modal open the page behind it is inert: one frame is the whole screen.
  const modal = await page.evaluate(() => !!document.querySelector("dialog[open]"))
  const bottom = modal ? 0 : await page.evaluate(() => document.documentElement.scrollHeight - window.innerHeight)
  const files = []
  const save = async (y, clip) => {
    await page.evaluate(top => window.scrollTo(0, top), y)
    await page.waitForTimeout(120)
    const path = `${OUT}${name}-${width}-${String(files.length + 1).padStart(2, "0")}.png`
    await page.screenshot({ path, clip })
    files.push(path)
  }
  let y = 0
  await save(modal ? await page.evaluate(() => window.scrollY) : 0)
  while (y < bottom) {
    const next = y + height - OVERLAP
    if (next < bottom) {
      await save(next)
      y = next
    } else {
      // The last frame sits at the bottom; keep only what the previous frame didn't show.
      const shown = y + height - bottom
      await save(bottom, { x: 0, y: shown, width, height: height - shown })
      y = bottom
    }
  }
  return files
}

async function capture(states, { reset = false } = {}) {
  for (const [width, height] of VIEWPORTS) {
    const mobile = width < 500
    const context = await browser.newContext({ viewport: { width, height }, deviceScaleFactor: 2,
      isMobile: mobile, hasTouch: mobile, reducedMotion: "reduce" })
    try {
      const page = await context.newPage()
      page.on("pageerror", error => console.log(`js error: ${error.message}`))
      for (const [name, state, steps] of states) {
        if (reset) {
          seed("clear_check_in")
          if (state !== "clear_check_in" && state !== "grouped_today") seed(state)
        }
        await steps(page)
        const files = await screenfuls(page, name, width, height)
        count += files.length
        console.log(`${name} @ ${width}: ${files.length} frame(s)`)
      }
    } finally {
      await context.close()
    }
  }
}

rmSync(OUT, { recursive: true, force: true })
mkdirSync(OUT, { recursive: true })
const selected = STATES.filter(([name]) => wanted(name))
const setupStates = selected.filter(([, state]) => state === "empty")
const emptyOwnerStates = selected.filter(([, state]) => state === "empty_owner")
const groupedStates = selected.filter(([, state]) => state === "grouped_today")
// These replace the seeded sessions, so they run last.
const forgottenStates = selected.filter(([, state]) => state === "forgotten_timer")
const eveningStates = selected.filter(([, state]) => state === "owner_evening")
const signedInStates = selected.filter(([, state]) => !["empty", "empty_owner", "grouped_today", "forgotten_timer", "owner_evening"].includes(state))
const browser = await chromium.launch({ executablePath: chromiumPath(), args: ["--font-render-hinting=none"] })
let count = 0
let seededSession, seededCourse
try {
  if (setupStates.length) {
    seed("empty")
    await capture(setupStates)
  }
  if (emptyOwnerStates.length) {
    seed("empty_owner")
    await capture(emptyOwnerStates)
  }
  if (signedInStates.length || groupedStates.length || forgottenStates.length) {
    const seedOutput = execSync(SEED, { encoding: "utf8" })
    seededSession = seedOutput.match(/^session=(\d+)$/m)?.[1]
    seededCourse = seedOutput.match(/^course=(\d+)$/m)?.[1]
  }
  if (signedInStates.length) {
    await capture(signedInStates, { reset: true })
    seed("clear_check_in")
  }
  if (groupedStates.length) {
    seed("grouped_today")
    await capture(groupedStates, { reset: true })
  }
  if (forgottenStates.length) await capture(forgottenStates, { reset: true })
  if (eveningStates.length) {
    seed("owner_evening")
    await capture(eveningStates)
  }
} finally {
  await browser.close()
}
console.log(`${count} screenshots in tmp/ui/screens/`)
