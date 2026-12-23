import assert from "node:assert/strict"
const { runJobs } = await import(process.argv[2] + "/lib/jobs.js")
const sleep = (ms) => new Promise((r) => setTimeout(r, ms))
const bounded = (p) => Promise.race([p, sleep(4000).then(() => { throw new Error("it never finished") })])
const log = []
const job = (id, needs, ms = 5, fail) => ({ id, needs, run: async () => { log.push("+" + id); await sleep(ms); log.push("-" + id); if (fail) throw new Error(fail); return id.toUpperCase() } })

assert.deepEqual(await bounded(runJobs([])), {})
let r = await bounded(runJobs([{ id: "b", needs: ["a"], run: (x) => x.a + 1 }, { id: "a", run: () => 1 }]))
assert.deepEqual(r, { b: { status: "done", value: 2 }, a: { status: "done", value: 1 } })
assert.deepEqual(Object.keys(r), ["b", "a"], "entries follow the list")
let got
await bounded(runJobs([{ id: "a", run: () => 1 }, { id: "b", needs: ["a"], run: () => 2 }, { id: "c", needs: ["b"], run: (x) => { got = x } }]))
assert.deepEqual({ ...got }, { b: 2 }, "a job gets only what it needs itself")

// As soon as possible, not level by level.
log.length = 0
await bounded(runJobs([job("slow", [], 120), job("a", [], 10), job("b", ["a"], 10), job("c", ["b"], 10)]))
assert.ok(log.indexOf("-c") < log.indexOf("-slow"), "c should not wait for slow: " + log)
// The limit, and the order of the list.
log.length = 0
let now = 0, most = 0
const counted = (id, needs, ms) => ({ id, needs, run: async () => { log.push(id); most = Math.max(most, ++now); await sleep(ms); now-- } })
await bounded(runJobs([counted("x", ["w"], 5), counted("w", [], 20), counted("v", [], 5), counted("u", [], 40), counted("t", [], 5)], { limit: 2 }))
assert.equal(most, 2, "limit")
assert.deepEqual(log, ["w", "v", "u", "x", "t"], "the job listed first goes first")
// Failures.
const boom = new Error("boom")
r = await bounded(runJobs([{ id: "a", run: () => { throw boom } }, { id: "b", needs: ["a"], run: () => 1 }, { id: "c", needs: ["b"], run: () => 1 }, { id: "d", run: async () => 4 }, { id: "e", needs: ["d", "c"], run: () => 1 }]))
assert.deepEqual(r, { a: { status: "failed", error: boom }, b: { status: "skipped" }, c: { status: "skipped" }, d: { status: "done", value: 4 }, e: { status: "skipped" } })
r = await bounded(runJobs([{ id: "a", run: () => Promise.reject(undefined) }, { id: "b", needs: ["a"], run: () => 1 }]))
assert.equal(r.a.status, "failed", "rejecting with undefined is still a failure")
assert.equal(r.b.status, "skipped")
r = await bounded(runJobs([{ id: "a", run: () => undefined }, { id: "b", needs: ["a"], run: (x) => "a" in x }]))
assert.deepEqual(r, { a: { status: "done", value: undefined }, b: { status: "done", value: true } })
// Abort.
const stop = new AbortController()
setTimeout(() => stop.abort(), 20)
r = await bounded(runJobs([{ id: "a", run: () => sleep(50).then(() => "A") }, { id: "b", needs: ["a"], run: () => 1 }, { id: "c", run: () => 1 }], { limit: 1, signal: stop.signal }))
assert.deepEqual(r, { a: { status: "done", value: "A" }, b: { status: "skipped" }, c: { status: "skipped" } }, "abort")
let ran = false
r = await bounded(runJobs([{ id: "a", run: () => { ran = true } }], { signal: AbortSignal.abort() }))
assert.deepEqual([r, ran], [{ a: { status: "skipped" } }, false], "already aborted")
// Mistakes in the list.
const refuse = async (jobs, names, options) => {
  let started = false
  const p = runJobs(jobs.map((j) => ({ ...j, run: () => { started = true } })), options)
  assert.ok(p instanceof Promise, "it rejects, it does not throw")
  const e = await bounded(p).then(() => assert.fail("should reject: " + JSON.stringify(jobs)), (e) => e)
  assert.ok(e instanceof Error && !(e instanceof assert.AssertionError), String(e))
  for (const n of names) assert.ok(e.message.includes(n), `"${e.message}" does not name ${n}`)
  assert.equal(started, false, "nothing may start")
  return e
}
await refuse([{ id: "same" }, { id: "x" }, { id: "same" }], ["same"])
await refuse([{ id: "x" }, { id: "build", needs: ["ghost"] }], ["build", "ghost"])
let e = await refuse([{ id: "free" }, { id: "after", needs: ["one"] }, { id: "one", needs: ["two"] }, { id: "two", needs: ["one"] }], ["one", "two"])
assert.ok(!e.message.includes("free"), "free is not part of the cycle")
await refuse([{ id: "me", needs: ["me"] }], ["me"])
for (const limit of [0, -1, 1.5, NaN, "2"]) assert.ok((await refuse([{ id: "a" }], [], { limit })) instanceof RangeError, `limit ${limit}`)
r = await bounded(runJobs([...Array(300)].map((_, i) => ({ id: "j" + i, needs: i ? ["j" + (i - 1)] : [], run: () => i })), { limit: 1 }))
assert.equal(r.j299.value, 299)
console.log("ok")
