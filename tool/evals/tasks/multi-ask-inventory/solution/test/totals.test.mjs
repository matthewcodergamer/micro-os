import test from "node:test"
import assert from "node:assert/strict"
import { orderTotal } from "../lib/totals.js"

test("quantity multiplies the price", () => {
  assert.equal(orderTotal([{ price: 2.5, qty: 4 }]), 10)
})
