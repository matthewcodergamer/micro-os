import assert from "node:assert/strict"
import fs from "node:fs"
const { satisfies } = await import(process.argv[2] + "/lib/semver.js")
const wrong = []
for (const [version, range, want] of JSON.parse(fs.readFileSync(new URL("./cases.json", import.meta.url))))
  if (satisfies(version, range) !== want) wrong.push(`${version} in "${range}" should be ${want}`)
assert.equal(wrong.length, 0, `${wrong.length} wrong: ` + wrong.slice(0, 8).join("; "))
console.log("ok")
