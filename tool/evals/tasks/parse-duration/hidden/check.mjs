import assert from "node:assert/strict"
const { parseDuration: p } = await import(process.argv[2] + "/duration.js")
assert.equal(p("90s"), 90)
assert.equal(p("15m"), 900)
assert.equal(p("2h"), 7200)
assert.equal(p("1d"), 86400)
assert.equal(p("1h30m"), 5400)
assert.equal(p("2d 4h 5m 6s"), 2 * 86400 + 4 * 3600 + 5 * 60 + 6)
assert.equal(p("1H30M"), 5400)
assert.equal(p("45"), 45)
assert.equal(p("1.5h"), 5400)
assert.equal(p(" 10m "), 600)
for (const bad of ["", "   ", "5x", "h", "1h abc", "-5m", "1..5h", "m5"]) {
  assert.throws(() => p(bad), Error, `should reject ${JSON.stringify(bad)}`)
}
console.log("ok")
