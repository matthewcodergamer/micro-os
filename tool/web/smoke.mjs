#!/usr/bin/env node
// Drives the browser edition in WebKit (Safari's engine) as an iPhone 11 and
// as a desktop window: waits for Flutter's first frame, unlocks with a touch
// swipe, picks the experience, opens Terminal and types a command, checks
// that the file it made is saved in IndexedDB and survives a reload, and
// takes a screenshot at each step, opens every app, then soaks one long
// session through all apps to catch memory that keeps growing. Records
// console errors, timings and the WebKit content-process memory. CI
// evidence, not a real-device test.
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

async function firstFrame(page) {
  return page.evaluate(() => new Promise((resolve) => {
    if (!document.getElementById("misty-boot")) return resolve(true)
    window.addEventListener("flutter-first-frame", () => resolve(true))
    setTimeout(() => resolve(false), 90000)
  }))
}

/// Flutter web draws on a canvas; its accessibility tree gives the test real
/// buttons and labels to find.
async function enableSemantics(page) {
  await page.evaluate(() => {
    const placeholder = document.querySelector("flt-semantics-placeholder")
    if (placeholder) placeholder.click()
  })
  await page.waitForTimeout(800)
}

/// A finger swipe as touch pointer events (what iOS Safari sends Flutter).
async function touchSwipe(page, x1, y1, x2, y2, steps = 14) {
  await page.evaluate(({ x1, y1, x2, y2, steps }) => new Promise((resolve) => {
    const fire = (type, x, y) => {
      const target = document.elementFromPoint(x, y) || document.body
      target.dispatchEvent(new PointerEvent(type, {
        bubbles: true, cancelable: true, composed: true, pointerId: 7, pointerType: "touch",
        isPrimary: true, clientX: x, clientY: y, buttons: type === "pointerup" ? 0 : 1, button: 0, pressure: 0.5,
      }))
    }
    fire("pointerdown", x1, y1)
    let i = 0
    const timer = setInterval(() => {
      i++
      fire("pointermove", x1 + ((x2 - x1) * i) / steps, y1 + ((y2 - y1) * i) / steps)
      if (i >= steps) {
        clearInterval(timer)
        fire("pointerup", x2, y2)
        resolve()
      }
    }, 16)
  }), { x1, y1, x2, y2, steps })
}

/// A finger tap as touch pointer events.
async function touchTap(page, x, y) {
  await touchSwipe(page, x, y, x, y, 1)
}

async function tapText(page, text) {
  const target = page.getByText(text, { exact: true }).first()
  await target.waitFor({ state: "attached", timeout: 8000 })
  const box = await target.boundingBox()
  if (!box) throw new Error(`no box for ${text}`)
  await page.mouse.click(box.x + box.width / 2, box.y + box.height / 2)
}

async function savedPaths(page) {
  return page.evaluate(() => new Promise((resolve) => {
    const open = indexedDB.open("misty-os")
    open.onerror = () => resolve([])
    open.onsuccess = () => {
      const db = open.result
      if (!db.objectStoreNames.contains("meta")) return resolve([])
      const req = db.transaction("meta").objectStore("meta").getAllKeys()
      req.onsuccess = () => resolve(req.result)
      req.onerror = () => resolve([])
    }
  }))
}

async function run(name, context, { phone }) {
  const page = await context.newPage()
  const errors = []
  const steps = []
  page.on("console", (m) => { if (m.type() === "error") errors.push(m.text().slice(0, 400)) })
  page.on("pageerror", (e) => errors.push(String(e).slice(0, 400)))
  const size = page.viewportSize()
  let n = 0
  const shot = async (label) => {
    const file = path.join(out, `${name}-${String(++n).padStart(2, "0")}-${label}.png`)
    await page.screenshot({ path: file })
    return path.basename(file)
  }
  const step = async (label, fn) => {
    try {
      await fn()
      steps.push({ step: label, ok: true, shot: await shot(label) })
    } catch (e) {
      steps.push({ step: label, ok: false, error: String(e).slice(0, 300), shot: await shot(label) })
    }
  }

  const started = Date.now()
  await page.goto(url, { waitUntil: "load", timeout: 120000 })
  const drawn = await firstFrame(page)
  const firstFrameMs = Date.now() - started
  await page.waitForLoadState("networkidle").catch(() => {})
  await page.waitForTimeout(1500)
  const rssAtStart = webkitRssMb()
  steps.push({ step: "first frame", ok: drawn, ms: firstFrameMs, shot: await shot("start") })

  await step("unlock with a swipe", async () => {
    if (phone) {
      await touchSwipe(page, size.width / 2, size.height * 0.94, size.width / 2, size.height * 0.25)
    } else {
      await page.mouse.move(size.width / 2, size.height * 0.95)
      await page.mouse.down()
      for (let i = 1; i <= 14; i++) await page.mouse.move(size.width / 2, size.height * (0.95 - i * 0.05))
      await page.mouse.up()
    }
    await page.waitForTimeout(1800)
  })
  await step("open Terminal and run commands", async () => {
    if (phone) {
      // The phone Dock has no labels: Files, Browser, Terminal, Claude.
      await touchTap(page, size.width * 0.61, size.height * 0.925)
    } else {
      // Dock: Finder, Launchpad, Browser, Terminal, ...
      await page.mouse.click(size.width * 0.456, size.height * 0.946)
    }
    await page.waitForTimeout(1800)
    // Tap into the terminal so the browser focuses Flutter's text input.
    if (phone) await touchTap(page, size.width / 2, size.height * 0.35)
    else await page.mouse.click(size.width / 2, size.height * 0.45)
    await page.waitForTimeout(800)
    await page.keyboard.type("mkdir saved-check && echo hello > saved-check/hi.txt && ls -l saved-check", { delay: 15 })
    await page.keyboard.press("Enter")
    await page.waitForTimeout(1500)
  })
  let saved = false
  await step("files are saved in IndexedDB", async () => {
    await page.waitForTimeout(1500)
    const paths = await savedPaths(page)
    saved = paths.includes("/misty/rootfs/root/saved-check/hi.txt")
    if (!saved) throw new Error(`not saved; ${paths.length} paths stored`)
  })
  let survived = false
  await step("files survive a reload", async () => {
    await page.reload({ waitUntil: "load" })
    await firstFrame(page)
    await page.waitForTimeout(2000)
    const paths = await savedPaths(page)
    survived = paths.includes("/misty/rootfs/root/saved-check/hi.txt")
    if (!survived) throw new Error("gone after reload")
  })
  // Every app opens: a deep link (?open=<app>) unlocks and opens it; Flutter
  // reports widget exceptions on the console, so a clean console plus a
  // screenshot is the evidence for each one.
  const apps = phone
    ? ["files", "notes", "calculator", "weather", "settings", "browser", "terminal", "opencode"]
    : ["files", "notes", "calculator", "weather", "settings", "browser", "terminal", "opencode", "claude", "desktop"]
  const appResults = []
  for (const app of apps) {
    const problems = []
    const onLog = (m) => {
      const t = m.text()
      if (/EXCEPTION CAUGHT|Another exception was thrown|Unsupported operation|was thrown while|RenderFlex overflowed/i.test(t)) problems.push(t.slice(0, 300))
    }
    const onErr = (e) => problems.push(String(e).slice(0, 300))
    page.on("console", onLog)
    page.on("pageerror", onErr)
    const sep = url.includes("?") ? "&" : "?"
    await page.goto(`${url}${sep}open=${app}`, { waitUntil: "load" })
    await firstFrame(page)
    await page.waitForTimeout(3000)
    const file = await shot(`app-${app}`)
    page.off("console", onLog)
    page.off("pageerror", onErr)
    appResults.push({ app, ok: problems.length === 0, problems, shot: file })
    steps.push({ step: `open ${app}`, ok: problems.length === 0, error: problems[0], shot: file })
  }
  const rssAfter = webkitRssMb()

  // Soak: one long session that switches through every app several times
  // with in-page links (#open=<app>, no reloads), the way a person uses it.
  // WebKit's memory is sampled after each round; if it keeps climbing the
  // tab would eventually be killed by iOS, so steady growth fails the run.
  const soak = { rounds: [], problems: [] }
  await page.goto(url, { waitUntil: "load" })
  await firstFrame(page)
  await page.waitForTimeout(2500)
  soak.startMb = webkitRssMb()
  const onSoakLog = (m) => {
    if (/EXCEPTION CAUGHT|Another exception was thrown|was thrown while/i.test(m.text())) soak.problems.push(m.text().slice(0, 300))
  }
  const onSoakErr = (e) => soak.problems.push(String(e).slice(0, 300))
  page.on("console", onSoakLog)
  page.on("pageerror", onSoakErr)
  // The agents boot the in-tab Linux (measured on its own below), which
  // would hide a leak in the apps themselves.
  const soakApps = apps.filter((a) => !["desktop", "opencode", "claude"].includes(a))
  for (let round = 1; round <= 4; round++) {
    for (const app of soakApps) {
      await page.evaluate((app) => { location.hash = `open=${app}` }, app)
      await page.waitForTimeout(1200)
    }
    await page.waitForTimeout(1500)
    soak.rounds.push(webkitRssMb())
  }
  page.off("console", onSoakLog)
  page.off("pageerror", onSoakErr)
  await shot("soak-end")
  // Round 1 opens every app for the first time; later rounds only switch
  // between them, so memory should level off after round 1.
  const [first, , , last] = soak.rounds
  soak.growthAfterFirstRoundMb = first != null && last != null ? last - first : null
  soak.ok = soak.problems.length === 0 && (soak.growthAfterFirstRoundMb == null || soak.growthAfterFirstRoundMb < 150)
  steps.push({ step: "soak: 4 rounds through every app", ok: soak.ok,
    error: soak.ok ? undefined : `memory ${soak.rounds.join(" -> ")} MB; ${soak.problems[0] || ""}` })

  // Real Linux: type "linux" in a fresh Terminal, wait for the x86-64
  // Alpine guest to boot in the tab, then run a command in it and read the
  // answer back from the console. iPhone profile only (it takes minutes).
  const linux = { ok: null }
  if (phone) {
    await step("real Linux boots in the Terminal and runs a command", async () => {
      await page.goto(url + "?open=terminal", { waitUntil: "load" })
      await firstFrame(page)
      await page.waitForTimeout(3000)
      await touchTap(page, size.width / 2, size.height * 0.35)
      await page.waitForTimeout(800)
      const before = webkitRssMb()
      const started = Date.now()
      await page.keyboard.type("linux", { delay: 20 })
      await page.keyboard.press("Enter")
      const status = await page.waitForFunction(
        () => window.mistyLinux && ["ready", "failed"].includes(window.mistyLinux.status) && window.mistyLinux.status,
        null, { timeout: 8 * 60e3, polling: 1000 }).then((h) => h.jsonValue())
      linux.bootSeconds = Math.round((Date.now() - started) / 1000)
      linux.status = status
      linux.rssBeforeMb = before
      linux.rssBootedMb = webkitRssMb()
      if (status !== "ready") throw new Error(`Linux status ${status}`)
      await page.keyboard.type("echo MISTY_$((6*7)) $(uname -m)", { delay: 20 })
      await page.keyboard.press("Enter")
      await page.waitForFunction(() => /MISTY_42 x86_64/.test(window.mistyLinux.backlog), null, { timeout: 120e3, polling: 500 })
      linux.commandSeconds = Math.round((Date.now() - started) / 1000) - linux.bootSeconds
      linux.ok = true
      await shot("linux-terminal")
    })
    if (linux.ok !== true) linux.ok = false
  }

  report.runs.push({ name, viewport: size, firstFrame: drawn, firstFrameMs, saved, survived, apps: appResults,
    webkitRssMbAtStart: rssAtStart, webkitRssMbAfter: rssAfter, soak, linux, errors, steps })
  await page.close()
}

/// Skips the first-run Phone/Desktop chooser (shared_preferences on the web
/// keeps JSON values in localStorage under "flutter.").
function presetExperience(context, mode) {
  return context.addInitScript((mode) => {
    if (localStorage.getItem("flutter.shell.experience_chosen") !== null) return
    localStorage.setItem("flutter.shell.experience_chosen", "true")
    localStorage.setItem("flutter.shell.mode", JSON.stringify(mode))
    localStorage.setItem("flutter.shell.cursor_mode", "false")
  }, mode)
}

const browser = await webkit.launch()
try {
  const phone = await browser.newContext({ ...devices["iPhone 11"] })
  await presetExperience(phone, "mobile")
  await run("iphone11", phone, { phone: true })
  await phone.close()
  const desktop = await browser.newContext({ viewport: { width: 1280, height: 800 } })
  await presetExperience(desktop, "desktop")
  await run("desktop", desktop, { phone: false })
  await desktop.close()
} finally {
  await browser.close()
}
fs.writeFileSync(path.join(out, "report.json"), JSON.stringify(report, null, 2))
console.log(JSON.stringify(report, null, 2))
const healthy = (r) => r.firstFrame && r.apps.every((a) => a.ok) && r.soak.ok && r.linux.ok !== false
for (const r of report.runs) {
  console.log(`${r.name}: first frame ${r.firstFrameMs} ms, apps ${r.apps.filter((a) => a.ok).length}/${r.apps.length}, ` +
    `soak memory ${r.soak.startMb} -> ${r.soak.rounds.join(" -> ")} MB` +
    (r.linux.ok == null ? "" : `, Linux ${r.linux.ok ? "booted in " + r.linux.bootSeconds + " s (" + r.linux.rssBeforeMb + " -> " + r.linux.rssBootedMb + " MB)" : "FAILED (" + r.linux.status + ")"}`) +
    `, ${healthy(r) ? "OK" : "FAILED"}`)
}
process.exit(report.runs.every(healthy) ? 0 : 1)
