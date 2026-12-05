// Screenful-by-screenful screenshots of Review at real viewports (1440×900, 1024×768, 390×844, scale 2).
// Run against a server seeded by script/ui/seed.rb owner:
//   UI_CHECK_URL=http://127.0.0.1:3954 node script/ui/shot_review.mjs [state] [path]
// Saves tmp/ui/review-<state>-<width>-01.png, -02.png, … one per screen from top to bottom.
import { chromium } from "playwright-core"
import { chromiumPath } from "./checks.mjs"
const BASE = process.env.UI_CHECK_URL ?? "http://127.0.0.1:3999"
const OUT = new URL("../../tmp/ui/", import.meta.url).pathname
const [state = "demo", path = "/progress"] = process.argv.slice(2)
const browser = await chromium.launch({ executablePath: chromiumPath() })
for (const [width, height] of [[1440, 900], [1024, 768], [390, 844]]) {
  const context = await browser.newContext({ viewport: { width, height }, deviceScaleFactor: 2, reducedMotion: "reduce" })
  const page = await context.newPage()
  await page.goto(`${BASE}${path}`)
  await page.evaluate(() => document.fonts.ready)
  await page.waitForTimeout(600) // charts render after the lazy ECharts import
  const total = await page.evaluate(() => document.documentElement.scrollHeight)
  // The sticky top bar covers the top 70 px of every later screen, so step by the uncovered height.
  const step = height - 70
  let frame = 1
  for (let y = 0; ; y += step) {
    await page.evaluate((top) => window.scrollTo(0, top), y)
    await page.waitForTimeout(150)
    await page.screenshot({ path: `${OUT}review-${state}-${width}-${String(frame).padStart(2, "0")}.png` })
    frame += 1
    if (y + height >= total) break
  }
  await context.close()
}
await browser.close()
