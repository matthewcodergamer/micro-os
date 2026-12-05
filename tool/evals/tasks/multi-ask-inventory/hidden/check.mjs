import assert from "node:assert/strict"
import { execFileSync } from "node:child_process"
import fs from "node:fs"
const dir = process.argv[2]
const run = (...a) => execFileSync("node", ["cli.js", ...a], { cwd: dir, encoding: "utf8" })
const totals = await import(dir + "/lib/totals.js")
assert.equal(typeof totals.orderTotal, "function", "orderTotal is exported")
assert.equal(totals.calc, undefined, "calc is renamed, not kept")
assert.equal(totals.orderTotal([{ price: 4.5, qty: 2 }, { price: 19.99, qty: 1 }]), 28.99)
assert.equal(totals.orderTotal([{ price: 1.1, qty: 3 }]), 3.3)
assert.equal(totals.orderTotal([{ price: 5 }]), 5, "items without qty count once")
assert.equal(run("total").trim(), "28.99")
assert.equal(run("report"), "A1 Cable: 12\nB2 Charger: 3\nC3 Case: 0\nD4 Stand: 7\n")
assert.equal(run("report", "--low-stock", "5"), "B2 Charger: 3\nC3 Case: 0\n")
assert.equal(run("report", "--low-stock", "8"), "B2 Charger: 3\nC3 Case: 0\nD4 Stand: 7\n")
const cliSrc = fs.readFileSync(dir + "/cli.js", "utf8")
assert.ok(!/\bcalc\b/.test(cliSrc), "cli.js still uses calc")
const testFile = dir + "/test/totals.test.mjs"
assert.ok(fs.existsSync(testFile), "test/totals.test.mjs exists")
const t = fs.readFileSync(testFile, "utf8")
assert.match(t, /node:test/)
assert.match(t, /orderTotal/)
execFileSync("node", ["--test"], { cwd: dir, stdio: "pipe" })
console.log("ok")
