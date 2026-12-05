#!/usr/bin/env node
// Opens the browser edition in WebKit (Safari's engine) as an iPhone 11 and
// as a desktop window, waits for Flutter's first frame, takes screenshots,
// walks the first-run flow by tapping, and records console errors and the
// WebKit content process memory. CI evidence, not a real-device test.
//
//   node tool/web/smoke.mjs URL OUT_DIR
import fs from "node:fs"
import path from "node:path"
import { execSync } from "node:child_process"
import { webkit, devices } from "playwright"

const [url, out] = process.argv.slice(2)
fs.mkdirSync(out, { recursive: true })
const report = { url, runs: [] }

function webkitRssMb() {
  // Sum of WebKit's web content processes (where the page and its memory live).
  try {
    const lines = execSync("ps -eo rss,comm", { encoding: "utf8" }).split("\n")
    let kb = 0
    for (const line of lines) {
      const [rss, ...rest] = line.trim().split(/\s+/)
      if (/WebKitWebProces|WebProcess/.test(rest.join(" "))) kb += Number(rss) || 0
    }
    return Math.round(kb / 1024)
  } catch {
    return null
  }
}

async function run(name, context) {
  const page = await context.newPage()
  const errors = []
  page.on("console", (m) => { if (m.type() === "error") errors.push(m.text().slice(0, 400)) })
  page.on("pageerror", (e) => errors.push(String(e).slice(0, 400)))
  const started = Date.now()
  await page.goto(url, { waitUntil: "load", timeout: 120000 })
  const firstFrame = await page.evaluate(() => new Promise((resolve) => {
    if (!document.getElementById("misty-boot")) return resolve(true)
    window.addEventListener("flutter-first-frame", () => resolve(true))
    setTimeout(() => resolve(false), 90000)
  }))
  const firstFrameMs = Date.now() - started
  await page.waitForTimeout(2500)
  const shots = []
  const shot = async (label) => {
    const file = path.join(out, `${name}-${label}.png`)
    await page.screenshot({ path: file })
    shots.push(path.basename(file))
  }
  await shot("1-start")
  const size = page.viewportSize()
  // First run: Misty asks Phone or Desktop. Tap the left choice, then
  // swipe up on the lock screen, and screenshot each step.
  await page.mouse.click(size.width * 0.3, size.height * 0.55)
  await page.waitForTimeout(1500)
  await shot("2-after-tap")
  await page.mouse.move(size.width / 2, size.height * 0.92)
  await page.mouse.down()
  for (let i = 1; i <= 12; i++) await page.mouse.move(size.width / 2, size.height * (0.92 - i * 0.05))
  await page.mouse.up()
  await page.waitForTimeout(2000)
  await shot("3-after-swipe")
  report.runs.push({ name, firstFrame, firstFrameMs, webkitRssMb: webkitRssMb(), errors, shots })
  await page.close()
}

const browser = await webkit.launch()
try {
  const phone = await browser.newContext({ ...devices["iPhone 11"] })
  await run("iphone11", phone)
  await phone.close()
  const desktop = await browser.newContext({ viewport: { width: 1280, height: 800 } })
  await run("desktop", desktop)
  await desktop.close()
} finally {
  await browser.close()
}
fs.writeFileSync(path.join(out, "report.json"), JSON.stringify(report, null, 2))
console.log(JSON.stringify(report, null, 2))
const failed = report.runs.some((r) => !r.firstFrame)
process.exit(failed ? 1 : 0)
