import assert from "node:assert/strict"
const { uniqueEmails: u } = await import(process.argv[2] + "/emails.js")
assert.deepEqual(u(["a@x.com", " A@X.com", "b@x.com", "a@x.com "]), ["a@x.com", "b@x.com"])
assert.deepEqual(u([]), [])
assert.deepEqual(u(["Z@x", "y@x", "z@X"]), ["Z@x", "y@x"])
const big = []
for (let i = 0; i < 200000; i++) big.push(`user${i % 120000}@Example.com`)
const t = performance.now()
const out = u(big)
const ms = performance.now() - t
assert.equal(out.length, 120000)
assert.equal(out[0], "user0@Example.com")
assert.ok(ms < 1500, `took ${Math.round(ms)} ms`)
console.log("ok", Math.round(ms), "ms")
