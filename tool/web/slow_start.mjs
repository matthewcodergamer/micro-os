// Opens Misty the way a phone on a slow connection does, and with the
// connection cut, in WebKit (Safari's engine) on this machine.
//
//   node tool/web/slow_start.mjs <site folder> <base path> <output folder>
//
// Files are gzipped and sent at a fixed speed shared by all requests, so the
// times compare one build with another. It is not an iPhone.
import * as playwright from "playwright"
const { devices } = playwright
import fs from "node:fs"
import http from "node:http"
import path from "node:path"
import zlib from "node:zlib"

const [folder, base, out] = process.argv.slice(2)
const root = path.resolve(folder)
fs.mkdirSync(out, { recursive: true })
const types = { ".html": "text/html", ".js": "text/javascript", ".mjs": "text/javascript", ".wasm": "application/wasm", ".json": "application/json", ".png": "image/png", ".jpg": "image/jpeg", ".ttf": "font/ttf", ".otf": "font/otf" }
const packed = new Map()

function serve({ mbps, cutAfter }) {
  let next = Date.now()
  let sent = 0
  const requests = {}
  const server = http.createServer((req, res) => {
    let name = decodeURIComponent(new URL(req.url, "http://x").pathname)
    if (!name.startsWith(base)) return res.writeHead(404).end()
    name = name.slice(base.length) || "index.html"
    const file = path.join(root, name)
    if (!file.startsWith(root) || !fs.existsSync(file) || !fs.statSync(file).isFile()) return res.writeHead(404).end()
    if (!packed.has(file)) packed.set(file, zlib.gzipSync(fs.readFileSync(file)))
    const body = packed.get(file)
    requests[name] = (requests[name] ?? 0) + 1
    res.writeHead(200, { "content-type": types[path.extname(file)] ?? "application/octet-stream", "content-encoding": "gzip", "content-length": body.length, "cache-control": "max-age=600" })
    const size = 16384
    let at = 0
    const step = () => {
      if (res.destroyed) return
      if (cutAfter && sent > cutAfter) return res.destroy()
      const piece = body.subarray(at, at + size)
      if (!piece.length) return res.end()
      at += piece.length
      sent += piece.length
      next = Math.max(next, Date.now()) + (piece.length * 8) / (mbps * 1000)
      setTimeout(() => { res.write(piece); step() }, next - Date.now())
    }
    step()
  })
  return new Promise((resolve) => server.listen(0, "127.0.0.1", () => resolve({
    url: `http://127.0.0.1:${server.address().port}${base}`, requests, sent: () => sent, close: () => { server.closeAllConnections(); server.close() },
  })))
}

const browser = await playwright[process.env.BROWSER ?? "webkit"].launch()
const report = {}
const look = (page) => page.evaluate(() => {
  const note = document.getElementById("misty-note")
  // Older builds have no button and a note that never changes.
  return note && { text: note.textContent, bar: document.querySelector("#misty-boot .bar i").style.transform, retry: !!document.getElementById("misty-retry")?.classList.contains("on") }
})

for (const mbps of [20, 5, 2]) {
  const site = await serve({ mbps })
  const context = await browser.newContext({ ...devices["iPhone 11"] })
  const page = await context.newPage()
  const seen = []
  const began = Date.now()
  await page.goto(site.url, { waitUntil: "commit" })
  let shot = false
  while (Date.now() - began < 150000) {
    const now = await look(page).catch(() => null)
    if (!now) { if (seen.length) break } else if (seen.at(-1)?.text !== now.text) seen.push({ ms: Date.now() - began, ...now })
    if (now && !shot && /[3-9]\d%/.test(now.text)) { shot = true; await page.screenshot({ path: path.join(out, `slow-${mbps}mbps.png`) }) }
    await page.waitForTimeout(150)
  }
  report[`${mbps} Mbps`] = {
    firstPictureSeconds: Math.round((Date.now() - began) / 100) / 10,
    megabytes: Math.round(site.sent() / 1e5) / 10,
    askedTwice: Object.entries(site.requests).filter(([, n]) => n > 1).map(([name]) => name),
    notes: seen.filter((_, i) => i % Math.ceil(seen.length / 8) === 0 || i === seen.length - 1).map((s) => `${(s.ms / 1000).toFixed(1)}s ${s.text}`),
  }
  await context.close()
  site.close()
}

const site = await serve({ mbps: 20, cutAfter: 2_000_000 })
const context = await browser.newContext({ ...devices["iPhone 11"] })
const page = await context.newPage()
await page.goto(site.url, { waitUntil: "commit" })
const began = Date.now()
let end = null
while (Date.now() - began < 40000 && !end?.retry) {
  end = await look(page).catch(() => null)
  await page.waitForTimeout(200)
}
await page.screenshot({ path: path.join(out, "cut-off.png") })
report["connection cut"] = { seconds: Math.round((Date.now() - began) / 100) / 10, ...end }
await browser.close()
site.close()
fs.writeFileSync(path.join(out, "slow-start.json"), JSON.stringify(report, null, 2))
console.log(JSON.stringify(report, null, 2))
if (!end?.retry) { console.error("a cut connection never offered Try Again"); process.exit(1) }
