import assert from "node:assert/strict"
const { saveAll } = await import(process.argv[2] + "/store.js")
const written = []
let active = 0, maxActive = 0
const write = async (r) => { active++; maxActive = Math.max(maxActive, active)
  await new Promise((d) => setTimeout(d, 30 - r * 5)); written.push(r); active-- }
const message = await saveAll([1, 2, 3, 4, 5], write)
assert.deepEqual(written, [1, 2, 3, 4, 5])
assert.equal(maxActive, 1)
assert.equal(message, "saved 5 records")
assert.equal(await saveAll([], write), "saved 0 records")
console.log("ok")
