import assert from "node:assert/strict"
import { execFileSync } from "node:child_process"
const dir = process.argv[2]
const run = (...a) => execFileSync("node", ["todo.js", ...a], { cwd: dir, encoding: "utf8" })
assert.equal(run("list"), "[ ] 1. Buy milk\n[x] 2. Ship v2\n")
const data = JSON.parse(run("list", "--json"))
assert.deepEqual(data, [{ id: 1, title: "Buy milk", done: false }, { id: 2, title: "Ship v2", done: true }])
const data2 = JSON.parse(run("--json", "list"))
assert.equal(data2.length, 2)
console.log("ok")
