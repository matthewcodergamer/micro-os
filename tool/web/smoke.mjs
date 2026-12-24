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

/// What the page's own process has written to and must keep ("private dirty"):
/// the closest thing here to the footprint iOS judges a tab by. WebKit's
/// shared code and its other processes are left out.
function footprintMb() {
  try {
    const pids = execSync("ps -eo pid,comm", { encoding: "utf8" }).split("\n")
      .filter((line) => /WebKitWebProces|WebProcess/.test(line)).map((line) => line.trim().split(/\s+/)[0])
    const kb = pids.map((pid) => {
      try { return Number(fs.readFileSync(`/proc/${pid}/smaps_rollup`, "utf8").match(/Private_Dirty:\s+(\d+)/)[1]) } catch { return 0 }
    })
    return Math.round(Math.max(...kb) / 1024)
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

  const unlock = async () => {
    if (phone) {
      await touchSwipe(page, size.width / 2, size.height * 0.94, size.width / 2, size.height * 0.25)
    } else {
      await page.mouse.move(size.width / 2, size.height * 0.95)
      await page.mouse.down()
      for (let i = 1; i <= 14; i++) {
        await page.mouse.move(size.width / 2, size.height * (0.95 - i * 0.05))
        await page.waitForTimeout(16)
      }
      await page.mouse.up()
    }
    await page.waitForTimeout(1800)
  }
  await step("unlock with a swipe", unlock)
  // The Terminal opens the tab's real x86-64 Linux: resumed from the saved
  // machine, or booted from its disk when this build has none.
  const linux = { ok: null }
  const linuxReady = async (what) => {
    const begun = Date.now()
    const status = await page.waitForFunction(
      () => window.mistyLinux && ["ready", "failed"].includes(window.mistyLinux.status) && window.mistyLinux.status,
      null, { timeout: 8 * 60e3, polling: 250 }).then((h) => h.jsonValue())
    linux[what] = Math.round((Date.now() - begun) / 100) / 10
    linux.status = status
    linux.resumed = await page.evaluate(() => window.mistyLinux.resumed)
    if (status !== "ready") throw new Error(`Linux status ${status}`)
  }
  const inLinux = async (command, expected, timeout = 120e3) => {
    await page.keyboard.type(command, { delay: 20 })
    await page.keyboard.press("Enter")
    await page.waitForFunction((re) => new RegExp(re).test(window.mistyLinux.screen(0)), expected, { timeout, polling: 250 })
  }
  await step("open Terminal and run commands in real Linux", async () => {
    // Clicked again if it landed while the desktop was still fading in: the
    // Terminal starts Linux as soon as it opens.
    linux.dockClicks = 0
    for (let opened = false; !opened && linux.dockClicks < 4;) {
      // On a busy machine the swipe can come before the lock screen listens.
      if (++linux.dockClicks > 2) await unlock()
      if (phone) {
        // The phone Dock has no labels: Files, Browser, Terminal, Claude.
        await touchTap(page, size.width * 0.61, size.height * 0.925)
      } else {
        // Dock: Finder, Launchpad, Browser, Terminal, ...
        await page.mouse.click(size.width * 0.456, size.height * 0.946)
      }
      opened = await page.waitForFunction(() => window.mistyLinux && window.mistyLinux.status !== "off", null, { timeout: 8000, polling: 100 })
        .then(() => true, () => false)
    }
    if (await page.evaluate(() => !window.mistyLinux || window.mistyLinux.status === "off")) throw new Error("the Terminal did not open")
    if (linux.dockClicks > 1) console.log(`${name}: the Dock needed ${linux.dockClicks} clicks`)
    await linuxReady("firstStartSeconds")
    // Tap into the terminal so the browser focuses Flutter's text input.
    if (phone) await touchTap(page, size.width / 2, size.height * 0.35)
    else await page.mouse.click(size.width / 2, size.height * 0.45)
    await page.waitForTimeout(800)
    await inLinux("mkdir saved-check && echo hello > saved-check/hi.txt && echo MADE_$((6*7))", "MADE_42")
  })
  let saved = false
  await step("Linux files are saved in IndexedDB", async () => {
    await page.waitForTimeout(5000)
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
  // The agents replace the machine with a larger one, which would hide a leak
  // in the apps themselves; the Terminal's Linux is running from the start.
  await page.evaluate(() => { location.hash = "open=terminal" })
  await step("Linux runs during the soak", async () => { await linuxReady("soakStartSeconds"); await page.waitForTimeout(3000) })
  soak.startMb = webkitRssMb()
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

  // Linux as it is used: opened from a link, its tools, and a file made
  // before two reloads.
  await step("Linux opens again with its tools and files", async () => {
    await page.goto(url + "?open=calculator", { waitUntil: "load" })
    await firstFrame(page)
    await page.waitForTimeout(2500)
    linux.rssBeforeMb = webkitRssMb()
    linux.footprintBeforeMb = footprintMb()
    await page.evaluate(() => { location.hash = "open=terminal" })
    await linuxReady("startSeconds")
    await page.waitForTimeout(1500)
    if (phone) await touchTap(page, size.width / 2, size.height * 0.35)
    else await page.mouse.click(size.width / 2, size.height * 0.45)
    await page.waitForTimeout(800)
    linux.rssRunningMb = webkitRssMb()
    linux.footprintRunningMb = footprintMb()
    const begun = Date.now()
    await inLinux("cat saved-check/hi.txt; echo ARCH_$(uname -m)", "hello\\s+ARCH_x86_64")
    linux.commandSeconds = Math.round((Date.now() - begun) / 100) / 10
    if (linux.resumed) await inLinux("git --version && python3 -c 'print(6*7)' && node -p '\"node\"+7*6'", "git version[^]*42[^]*node42")
    linux.ok = true
    await shot("linux-terminal")
    linux.internet = await inLinux("curl -sIo /dev/null -w 'WEB_%{http_code}' https://example.com; echo", "WEB_200", 60e3).then(() => true, () => false)
  })
  if (linux.ok !== true) linux.ok = false

  // OpenCode, already open on its own saved machine: how long until its
  // screen is there, what it costs, and one real answer (one request to a
  // free model per run). The answer is measured, not a gate: it depends on
  // the model's servers and their free usage limit.
  const agent = { ok: false }
  if (phone) {
    await page.goto(url + "?open=calculator", { waitUntil: "load" })
    await firstFrame(page)
    await page.waitForTimeout(2500)
    agent.rssBeforeMb = webkitRssMb()
    agent.footprintBeforeMb = footprintMb()
    const begun = Date.now()
    await page.evaluate(() => { location.hash = "open=opencode" })
    // The highest it gets while OpenCode loads: iOS would close the tab then.
    agent.footprintPeakMb = 0
    const peak = setInterval(() => { agent.footprintPeakMb = Math.max(agent.footprintPeakMb, footprintMb() || 0) }, 200)
    const on = (re, timeout) => page.waitForFunction((re) => new RegExp(re, "i").test(window.mistyLinux?.screen(1) || ""), re, { timeout, polling: 250 })
      .then(() => true, () => false)
    agent.ok = await on("Ask anything", 4 * 60e3)
    agent.seconds = Math.round((Date.now() - begun) / 100) / 10
    agent.kind = await page.evaluate(() => window.mistyLinux?.kind)
    agent.resumed = await page.evaluate(() => window.mistyLinux?.resumed)
    await page.waitForTimeout(3000)
    clearInterval(peak)
    agent.rssMb = webkitRssMb()
    agent.footprintMb = footprintMb()
    await shot("opencode-screen").catch(() => {})
    // The processor time OpenCode takes while nobody uses it, right after it
    // resumed and a minute later: a phone's battery pays for it.
    let samples = 0
    const idle = async (seconds) => {
      const end = `TOP_END_${++samples}`
      await page.evaluate(([s, n]) => window.mistyLinux.run(0, `clear; top -b -d ${s} -n 2 | grep '[o]pencode' | tail -2; echo TOP""_END_${n}`), [seconds, samples])
      await page.waitForFunction((end) => window.mistyLinux.screen(0).includes(end), end, { timeout: 90e3, polling: 500 }).catch(() => {})
      const lines = await page.evaluate(() => window.mistyLinux.screen(0).split("\x1b[2J").pop())
      return [...lines.matchAll(/(\d+)% (\S*opencode \S+)/g)].map((m) => `${m[2]} ${m[1]}%`).join(", ")
    }
    agent.cpuAtFirst = await idle(10).catch((e) => String(e))
    await page.waitForTimeout(45000)
    agent.cpuLater = await idle(10).catch((e) => String(e))
    agent.rssIdleMb = webkitRssMb()
    agent.footprintIdleMb = footprintMb()
    if (agent.ok) {
      await touchTap(page, size.width / 2, size.height * 0.3)
      await page.waitForTimeout(800)
      await page.keyboard.type("What is 1234 + 4321? Reply with only the number.", { delay: 60 })
      await page.waitForTimeout(3000)
      await shot("opencode-typed").catch(() => {})
      const asked = Date.now()
      await page.keyboard.press("Enter")
      agent.answered = await on("5555", 8 * 60e3)
      agent.answerSeconds = Math.round((Date.now() - asked) / 1000)
      agent.rssAnsweredMb = webkitRssMb()
      agent.footprintAnsweredMb = footprintMb()
      await page.waitForTimeout(1500)
      await shot("opencode-answer").catch(() => {})
    }
    agent.tail = await page.evaluate(() => (window.mistyLinux?.screen(1) || "").slice(-600)).catch((e) => String(e))
    steps.push({ step: "OpenCode opens in the browser's Linux", ok: agent.ok, ...agent })
  }

  report.runs.push({ name, viewport: size, firstFrame: drawn, firstFrameMs, saved, survived, apps: appResults,
    webkitRssMbAtStart: rssAtStart, webkitRssMbAfter: rssAfter, soak, linux, agent, errors, steps })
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

// Each profile gets its own browser: memory is measured over all of WebKit's
// processes, and the phone run ends with OpenCode's 2 to 3 GB machine.
for (const [name, options, mode] of [
  ["iphone11", { ...devices["iPhone 11"] }, "mobile"],
  ["desktop", { viewport: { width: 1280, height: 800 } }, "desktop"],
]) {
  const browser = await webkit.launch()
  try {
    const context = await browser.newContext(options)
    await presetExperience(context, mode)
    await run(name, context, { phone: mode === "mobile" })
    await context.close()
  } finally {
    await browser.close()
  }
}
fs.writeFileSync(path.join(out, "report.json"), JSON.stringify(report, null, 2))
console.log(JSON.stringify(report, null, 2))
const healthy = (r) => r.firstFrame && r.apps.every((a) => a.ok) && r.soak.ok && r.linux.ok && (r.name !== "iphone11" || r.agent.ok)
for (const r of report.runs) {
  console.log(`${r.name}: first frame ${r.firstFrameMs} ms, apps ${r.apps.filter((a) => a.ok).length}/${r.apps.length}, ` +
    `soak memory ${r.soak.startMb} -> ${r.soak.rounds.join(" -> ")} MB` +
    `, Linux ${r.linux.ok ? "" : "FAILED "}${r.linux.resumed ? "resumed" : "booted"} in ${r.linux.firstStartSeconds}/${r.linux.startSeconds} s ` +
    `(${r.linux.footprintBeforeMb} -> ${r.linux.footprintRunningMb} MB), command ${r.linux.commandSeconds} s, internet ${r.linux.internet}` +
    (r.agent.seconds ? `, OpenCode ${r.agent.ok ? "open" : "NOT open"} after ${r.agent.seconds} s (${r.agent.footprintBeforeMb} -> ${r.agent.footprintMb} MB, peak ${r.agent.footprintPeakMb} MB, idle ${r.agent.footprintIdleMb} MB)` +
      `, ${r.agent.answered ? `answered in ${r.agent.answerSeconds} s (${r.agent.footprintAnsweredMb} MB)` : "no answer"}, idle processor ${r.agent.cpuAtFirst} then ${r.agent.cpuLater}` : "") +
    `, ${healthy(r) ? "OK" : "FAILED"}`)
}
process.exit(report.runs.every(healthy) ? 0 : 1)
