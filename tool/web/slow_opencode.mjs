// Opens OpenCode the way a phone does that has never been here: its machine
// comes over a real-world connection, not from this computer. Fails when the
// window stands empty, or when OpenCode needs many more files to draw itself.
//
//   node tool/web/slow_opencode.mjs <site folder> <base path> <output folder> [Mbps]
//
// BROWSER=chromium|webkit. It is not an iPhone.
import * as playwright from "playwright"
import fs from "node:fs"
import http from "node:http"
import path from "node:path"

const [folder, base, out, speed = "20"] = process.argv.slice(2)
const root = path.resolve(folder)
const mbps = Number(speed)
const LATENCY = 100
fs.mkdirSync(out, { recursive: true })
const types = { ".html": "text/html", ".js": "text/javascript", ".mjs": "text/javascript", ".wasm": "application/wasm", ".json": "application/json", ".png": "image/png", ".jpg": "image/jpeg" }

let next = 0
let sent = 0
const asked = [] // [ms, name]
const server = http.createServer((req, res) => {
  const name = decodeURIComponent(new URL(req.url, "http://x").pathname)
  const file = path.join(root, name.slice(base.length) || "index.html")
  if (!name.startsWith(base) || !file.startsWith(root) || !fs.existsSync(file) || !fs.statSync(file).isFile()) return res.writeHead(404).end()
  asked.push([Date.now(), name.slice(base.length)])
  const body = fs.readFileSync(file)
  // Misty itself is not what is measured here: only Linux comes slowly.
  const slow = name.includes("/linux/")
  setTimeout(() => {
    res.writeHead(200, { "content-type": types[path.extname(file)] ?? "application/octet-stream", "content-length": body.length, "cache-control": "max-age=600" })
    if (!slow) return res.end(body)
    let at = 0
    const step = () => {
      if (res.destroyed) return
      const piece = body.subarray(at, at + 32768)
      if (!piece.length) return res.end()
      at += piece.length
      sent += piece.length
      next = Math.max(next, Date.now()) + (piece.length * 8) / (mbps * 1000)
      setTimeout(() => { res.write(piece); step() }, next - Date.now())
    }
    step()
  }, slow ? LATENCY : 0)
})
await new Promise((resolve) => server.listen(0, "127.0.0.1", resolve))

const browser = await playwright[process.env.BROWSER ?? "webkit"].launch()
const { defaultBrowserType, ...phone } = playwright.devices["iPhone 11"]
const context = await browser.newContext(phone)
await context.addInitScript(() => {
  localStorage.setItem("flutter.shell.experience_chosen", "true")
  // Notes what the machine says, and what OpenCode prints, as it happens.
  const wait = setInterval(() => {
    if (!window.mistyLinux) return
    clearInterval(wait)
    const log = (window.__linux = { status: [], printed: 0, drewAt: 0 })
    mistyLinux.onStatus((status, detail) => log.status.push([Date.now(), status, detail ?? ""]))
    mistyLinux.onData(1, (text) => { if ((log.printed += text.length) > 1500 && !log.drewAt) log.drewAt = Date.now() })
  }, 10)
})
const page = await context.newPage()
// A proxy that takes the call and then says nothing, the worst kind.
if (process.env.PROXY === "silent") await page.routeWebSocket(/wisp/, () => {})
const began = Date.now()
await page.goto(`http://127.0.0.1:${server.address().port}${base}?open=opencode`, { waitUntil: "load" })
const limit = began + 420000
let state = null
let shots = 0
while (Date.now() < limit) {
  await page.waitForTimeout(500)
  state = await page.evaluate(() => window.__linux).catch(() => null)
  if (Date.now() - began > (shots + 1) * 15000 && shots < 12) await page.screenshot({ path: path.join(out, `opencode-${String(++shots * 15).padStart(3, "0")}s.png`) })
  if (state?.drewAt || state?.status.at(-1)?.[1] === "failed") break
}
await page.waitForTimeout(4000)
await page.screenshot({ path: path.join(out, "opencode-drawn.png") })
const at = (name) => state?.status.find(([, status]) => status === name)?.[0]
const secs = (ms) => ms ? Math.round((ms - began) / 100) / 10 : null
const woke = at("booting")
// Between two signs of life the window looks frozen.
const signs = [began, ...(state?.status ?? []).map(([ms]) => ms), state?.drewAt || Date.now()].sort((a, b) => a - b)
const report = {
  mbps,
  downloadedMb: Math.round(sent / 1e5) / 10,
  memoryThereSeconds: secs(woke),
  readySeconds: secs(at("ready")),
  drawnSeconds: secs(state?.drewAt),
  piecesOfDiskBeforeDrawing: asked.filter(([ms, name]) => /^linux\/disk\/.*\.gz$/.test(name) && woke && ms > woke && ms < (state?.drewAt || Infinity)).length,
  longestSilenceSeconds: Math.round(Math.max(...signs.slice(1).map((ms, i) => ms - signs[i])) / 100) / 10,
  failed: state?.status.find(([, status]) => status === "failed")?.[2],
}
console.log(JSON.stringify(report, null, 2))
fs.writeFileSync(path.join(out, "slow-opencode.json"), JSON.stringify(report, null, 2))
await browser.close()
const problem = !report.drawnSeconds ? "OpenCode never drew itself"
  : report.readySeconds && report.drawnSeconds > report.readySeconds + 3 ? "the window was empty after Linux said it was ready"
  : report.piecesOfDiskBeforeDrawing > 25 ? "OpenCode's files were not saved with its machine"
  : ""
if (problem) { console.error(problem); process.exit(1) }
process.exit(0)
