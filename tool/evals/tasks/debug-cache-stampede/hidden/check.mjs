import assert from "node:assert/strict"
const { getUser, clear } = await import(process.argv[2] + "/cache.js")
let calls = 0
const api = async (id) => { calls++; await new Promise((r) => setTimeout(r, 20)); return { id, name: "user" + id } }
const results = await Promise.all(Array.from({ length: 20 }, () => getUser(7, api)))
assert.equal(calls, 1, `expected 1 API call, got ${calls}`)
assert.ok(results.every((r) => r.name === "user7"))
await getUser(7, api)
assert.equal(calls, 1, "cached after success")
clear(); calls = 0
let fail = true
const flaky = async (id) => { calls++; await new Promise((r) => setTimeout(r, 5)); if (fail) throw new Error("down"); return { id } }
await assert.rejects(() => getUser(1, flaky), /down/)
fail = false
const ok = await getUser(1, flaky)
assert.deepEqual(ok, { id: 1 })
assert.equal(calls, 2, "the failure was not cached")
clear(); calls = 0
const both = await Promise.allSettled([getUser(2, flaky), getUser(3, flaky)])
assert.equal(calls, 2, "different ids are separate calls")
assert.ok(both.every((r) => r.status === "fulfilled"))
console.log("ok")
