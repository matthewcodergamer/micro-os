import assert from "node:assert/strict"
import test from "node:test"
import { runImport } from "../lib/import.js"

test("copies the orders in the order of the list", async () => {
  const orders = { a: { customer: "Ana", lines: [{ cents: 100, count: 2 }] }, b: { customer: "Bo", lines: [] } }
  let written
  const source = {
    list: async () => ["a", "b"],
    read: (id) => new Promise((done) => setTimeout(() => done(orders[id]), id === "a" ? 10 : 1)),
    close: async () => {},
  }
  const sink = { write: async (report) => { written = report } }
  const report = await runImport({ source, sink })
  assert.deepEqual(report, { orders: [{ id: "a", customer: "Ana", cents: 200 }, { id: "b", customer: "Bo", cents: 0 }], failed: [], cents: 200 })
  assert.equal(written, report)
})
