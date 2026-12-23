import assert from "node:assert/strict"
const { orderTotal, receipt } = await import(process.argv[2] + "/lib/orders.js")
const items = [{ price: 10, qty: 2 }, { price: 5.5, qty: 1 }]
assert.equal(orderTotal({ customer: { name: "Ann", level: "gold" }, items, shipping: 4 }), 26.95)
assert.equal(orderTotal({ customer: { name: "Ann", level: "gold" }, items }), 22.95)
assert.equal(orderTotal({ customer: { name: "Bo", level: "silver" }, items, shipping: 4 }), 29.5)
assert.equal(orderTotal({ customer: { name: "Cy" }, items, shipping: 4 }), 29.5)
assert.equal(receipt({ items, shipping: 4 }), "Guest: $29.50", "guest orders have no customer")
assert.equal(receipt({ customer: null, items }), "Guest: $25.50")
assert.equal(orderTotal({ customer: { name: "Di", level: "gold" }, items: [], shipping: 4 }), 4)
console.log("ok")
