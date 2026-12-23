import assert from "node:assert/strict"
import { spawnSync } from "node:child_process"
import fs from "node:fs"
import os from "node:os"
import path from "node:path"
import { pathToFileURL } from "node:url"
const repo = path.resolve(process.argv[2])
const load = (file) => import(pathToFileURL(path.join(repo, file)).href)
const { runImport } = await load("lib/import.js")
const { openSource } = await load("lib/source.js")
const { openSink } = await load("lib/sink.js")
const failures = []
const lost = []
process.on("unhandledRejection", (error) => lost.push(error))
const wait = (ms) => new Promise((done) => setTimeout(done, ms))
const check = async (name, fn) => {
  const limit = new Promise((_, no) => setTimeout(() => no(new Error("never finished")), 4000).unref())
  try { await Promise.race([fn(), limit]) } catch (e) { failures.push(`${name}: ${String(e.message).split("\n").slice(0, 8).join(" ")}`) }
}
const order = (n) => ({ customer: `c${n}`, lines: [{ cents: n, count: 1 }] })
/** A shop of [count] orders that notes everything it is asked for. */
function shop(count, read = async (id) => order(+id), more = {}) {
  const log = { reads: [], running: 0, most: 0, closed: 0, runningAtClose: 0, written: [] }
  const source = {
    async list() { return Array.from({ length: count }, (_, i) => String(i)) },
    async read(id) {
      log.reads.push(id); log.running++; log.most = Math.max(log.most, log.running)
      try { await wait(3); return await read(id, log) } finally { log.running-- }
    },
    async close() { log.closed++; log.runningAtClose = log.running },
    ...more.source,
  }
  const sink = { async write(report) { log.written.push(report); await more.write?.() } }
  return { source, sink, log }
}
const reject = async (promise) => { try { await promise } catch (e) { return e } throw new Error("it did not reject") }

await check("in order, a few at a time", async () => {
  const s = shop(10, async (id) => { await wait(12 - id); return order(+id) })
  const report = await runImport({ ...s })
  assert.deepEqual(report.orders.map((o) => o.id), [..."0123456789"]); assert.equal(report.cents, 45); assert.deepEqual(report.failed, [])
  assert.equal(s.log.most, 3); assert.equal(s.log.closed, 1); assert.equal(s.log.written.length, 1)
  const five = shop(10); await runImport({ ...five, limit: 5 }); assert.equal(five.log.most, 5)
  const one = shop(4); await runImport({ ...one, limit: 1 }); assert.equal(one.log.most, 1)
})
await check("no orders", async () => {
  const s = shop(0); assert.deepEqual(await runImport({ ...s }), { orders: [], failed: [], cents: 0 })
  assert.equal(s.log.written.length, 1); assert.equal(s.log.closed, 1)
})
await check("retries", async () => {
  const tries = {}
  const s = shop(3, async (id) => {
    tries[id] = (tries[id] || 0) + 1
    if (id === "0" && tries[id] < 3) throw Object.assign(new Error("busy"), { retry: true })
    if (id === "1") throw Object.assign(new Error("busy"), { retry: true })
    if (id === "2") throw new Error("gone")
    return order(+id)
  })
  const report = await runImport({ ...s })
  assert.deepEqual(tries, { 0: 3, 1: 3, 2: 1 }); assert.deepEqual([...report.failed].sort(), ["1", "2"]); assert.deepEqual(report.orders.map((o) => o.id), ["0"]); assert.equal(s.log.closed, 1)
})
await check("a source that throws at once", async () => {
  const s = shop(2, undefined, { source: { read: () => { throw new Error("sync") } } })
  assert.deepEqual((await runImport({ ...s })).failed, ["0", "1"])
})
await check("the list fails", async () => {
  const s = shop(2, undefined, { source: { list: async () => { throw new Error("no list") } } })
  assert.equal((await reject(runImport({ ...s }))).message, "no list"); assert.equal(s.log.closed, 1); assert.equal(s.log.written.length, 0)
})
await check("writing fails, closing too", async () => {
  let closed = 0
  const s = shop(2, undefined, { write: async () => { throw new Error("disk full") }, source: { close: async () => { closed++; throw new Error("close failed") } } })
  assert.equal((await reject(runImport({ ...s }))).message, "disk full"); assert.equal(closed, 1)
  const t = shop(2, undefined, { source: { close: async () => { throw new Error("close failed") } } })
  assert.equal((await reject(runImport({ ...t }))).message, "close failed")
})
await check("a program error comes out", async () => {
  const s = shop(9, async (id) => { if (id === "1") return { customer: "x" }; await wait(15); return order(+id) })
  const error = await reject(runImport({ ...s }))
  assert.ok(error instanceof TypeError, `it rejected with ${error}`); assert.equal(s.log.closed, 1); assert.equal(s.log.runningAtClose, 0); assert.equal(s.log.written.length, 0)
})
await check("aborted before it begins", async () => {
  const s = shop(4); const reason = new Error("stop")
  assert.equal(await reject(runImport({ ...s, signal: AbortSignal.abort(reason) })), reason)
  assert.equal(s.log.reads.length, 0); assert.equal(s.log.written.length, 0); assert.equal(s.log.closed, 1)
})
await check("aborted while reading", async () => {
  const c = new AbortController(); const reason = new Error("stop")
  const s = shop(12, async (id) => { if (id === "4") { c.abort(reason); await wait(20) } return order(+id) })
  assert.equal(await reject(runImport({ ...s, signal: c.signal })), reason)
  assert.ok(s.log.reads.length <= 7, `${s.log.reads.length} reads were started`); assert.equal(s.log.closed, 1); assert.equal(s.log.runningAtClose, 0); assert.equal(s.log.written.length, 0)
  const before = s.log.reads.length; await wait(30); assert.equal(s.log.reads.length, before)
})
await check("aborted between tries", async () => {
  const c = new AbortController(); const reason = { any: "value" }
  const s = shop(1, async () => { c.abort(reason); throw Object.assign(new Error("busy"), { retry: true }) })
  assert.equal(await reject(runImport({ ...s, signal: c.signal })), reason); assert.equal(s.log.reads.length, 1); assert.equal(s.log.written.length, 0)
})
await check("aborted during the last read", async () => {
  const c = new AbortController(); const reason = new Error("stop")
  const s = shop(2, async (id) => { if (id === "1") c.abort(reason); return order(+id) })
  assert.equal(await reject(runImport({ ...s, signal: c.signal })), reason); assert.equal(s.log.written.length, 0)
})
await check("aborted while listing", async () => {
  const c = new AbortController(); const reason = new Error("stop")
  const s = shop(2, undefined, { source: { list: async () => { c.abort(reason); return ["0", "1"] } } })
  assert.equal(await reject(runImport({ ...s, signal: c.signal })), reason); assert.equal(s.log.reads.length, 0)
})
await check("an abort while writing comes too late", async () => {
  const c = new AbortController()
  const s = shop(2, undefined, { write: async () => { c.abort(new Error("stop")); await wait(5) } })
  assert.equal((await runImport({ ...s, signal: c.signal })).orders.length, 2)
})
const dir = fs.mkdtempSync(path.join(os.tmpdir(), "async-"))
const from = path.join(dir, "shop.json"), to = path.join(dir, "report.json")
fs.writeFileSync(from, JSON.stringify({ orders: { x: order(5), y: { broken: true }, z: order(7) } }))
await check("the files", async () => {
  const source = await openSource(from)
  assert.deepEqual(await source.list(), ["x", "y", "z"]); assert.equal((await source.read("x")).customer, "c5")
  assert.match((await reject(source.read("y"))).message, /order y cannot be read/); await source.close(); await reject(source.read("x"))
  await openSink(to).write({ a: 1 }); assert.equal(fs.readFileSync(to, "utf8"), '{\n  "a": 1\n}\n')
  await reject(openSource(path.join(dir, "none.json"))); await reject(openSink(path.join(dir, "no", "where")).write({}))
})
const run = (...args) => spawnSync(process.execPath, [path.join(repo, "bin/import.js"), ...args], { encoding: "utf8", timeout: 15000 })
await check("the command", async () => {
  let p = run(from, to); assert.equal(p.status, 0, p.stderr); assert.equal(p.stdout, "2 orders, 1 failed\n")
  assert.deepEqual(JSON.parse(fs.readFileSync(to, "utf8")), { orders: [{ id: "x", customer: "c5", cents: 5 }, { id: "z", customer: "c7", cents: 7 }], failed: ["y"], cents: 12 })
  p = run(from); assert.equal(p.status, 2); assert.match(p.stderr, /usage/)
  p = run(path.join(dir, "none.json"), to); assert.equal(p.status, 1); assert.match(p.stderr, /ENOENT/); assert.doesNotMatch(p.stderr, /\n\s+at /)
  p = run(from, path.join(dir, "no", "where")); assert.equal(p.status, 1); assert.doesNotMatch(p.stderr, /\n\s+at /)
})
await check("the project's tests", async () => {
  const p = spawnSync(process.execPath, ["--test"], { cwd: repo, encoding: "utf8", timeout: 40000 })
  assert.equal(p.status, 0, (p.stdout + p.stderr).slice(-400)); assert.doesNotMatch(p.stdout, /# tests 0\b/)
})
await check("README.md", async () => assert.match(fs.readFileSync(path.join(repo, "README.md"), "utf8"), /signal|abort/i))
await wait(20)
if (lost.length) failures.push(`lost rejections: ${lost.map(String).join(", ")}`)
if (failures.length) { console.error(failures.slice(0, 10).join("\n")); process.exit(1) }
console.log("ok")
process.exit(0)
