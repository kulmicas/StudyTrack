// Screenshots of Today at the Figma reference widths (1440, 1024, 390). Run against a server seeded by
// script/ui/seed.rb owner: UI_CHECK_URL=http://127.0.0.1:3912 node script/ui/shot_today.mjs
import { chromium } from "playwright-core"
import { chromiumPath } from "./checks.mjs"
const BASE = process.env.UI_CHECK_URL ?? "http://127.0.0.1:3999"
const OUT = new URL("../../tmp/ui/", import.meta.url).pathname
const browser = await chromium.launch({ executablePath: chromiumPath() })
for (const width of [1440, 1024, 390]) {
  const context = await browser.newContext({ viewport: { width, height: 1000 }, deviceScaleFactor: 1, reducedMotion: "reduce" })
  const page = await context.newPage()
  await page.goto(`${BASE}/`)
  await page.evaluate(() => document.fonts.ready)
  await page.screenshot({ path: `${OUT}today-figma-${width}.png`, fullPage: true })
  await context.close()
}
await browser.close()
