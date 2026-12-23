import assert from "node:assert/strict"
import test from "node:test"
import { runImport } from "../lib/import.js"

test("copies the orders in the order of the list", (t, done) => {
  const orders = { a: { customer: "Ana", lines: [{ cents: 100, count: 2 }] }, b: { customer: "Bo", lines: [] } }
  let written
  const source = {
    list: (callback) => callback(null, ["a", "b"]),
    read: (id, callback) => setTimeout(() => callback(null, orders[id]), id === "a" ? 10 : 1),
    close: (callback) => callback(),
  }
  const sink = { write: (report, callback) => { written = report; callback() } }
  runImport({ source, sink }, (error, report) => {
    assert.ifError(error)
    assert.deepEqual(report, { orders: [{ id: "a", customer: "Ana", cents: 200 }, { id: "b", customer: "Bo", cents: 0 }], failed: [], cents: 200 })
    assert.equal(written, report)
    done()
  })
})
