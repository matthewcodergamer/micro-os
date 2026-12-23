import assert from "node:assert/strict"
const src = process.argv[2] + "/src/"
const { Store } = await import(src + "store.js")
const { checkout } = await import(src + "checkout.js")
const { reserve, release } = await import(src + "stock.js")
const { discount } = await import(src + "coupons.js")
const { exportMonth } = await import(src + "export.js")
const shop = (stock = 5) => new Store([{ id: "blue", name: "Blue Mountain", price: 19.99, stock }, { id: "dark", name: "Dark roast", price: 7.35, stock }, { id: "tin", name: "Tin", price: 3.33, stock }])
const stock = (s, id) => s.products.get(id).stock
const pay = async () => {}
const now = new Date("2026-12-23T15:00:00Z")

let s = shop(1)
let r = await Promise.allSettled([1, 2, 3, 4].map((n) => checkout(s, { customer: "c" + n, items: [{ id: "blue", qty: 1 }], pay, now })))
assert.equal(r.filter((x) => x.status === "fulfilled").length, 1, "one bag, one buyer")
assert.equal(stock(s, "blue"), 0)
assert.match(String(r.find((x) => x.status === "rejected").reason.message), /sold out/)
s = shop(3)
await Promise.all([1, 2, 3].map(() => checkout(s, { customer: "c", items: [{ id: "blue", qty: 1 }], pay, now })))
assert.equal(stock(s, "blue"), 0, "three bags for three buyers at once")
s = shop(4)
await Promise.all([release(s, [{ id: "dark", qty: 2 }]), release(s, [{ id: "dark", qty: 3 }]), reserve(s, [{ id: "dark", qty: 1 }])])
assert.equal(stock(s, "dark"), 8, "bags coming back at the same moment")

s = shop()
await assert.rejects(checkout(s, { customer: "c", items: [{ id: "blue", qty: 2 }, { id: "dark", qty: 1 }], pay: async () => { throw new Error("card refused") }, now }), /card refused/)
assert.deepEqual([stock(s, "blue"), stock(s, "dark"), s.orders.length], [5, 5, 0], "a refused card puts the bags back")
await assert.rejects(checkout(s, { customer: "c", items: [{ id: "blue", qty: 2 }, { id: "dark", qty: 9 }], pay, now }), /sold out/)
assert.deepEqual([stock(s, "blue"), stock(s, "dark")], [5, 5], "sold out halfway puts the first bags back")
await assert.rejects(checkout(s, { customer: "c", items: [{ id: "blue", qty: 1 }, { id: "nope", qty: 1 }], pay, now }), /unknown product/)
assert.equal(stock(s, "blue"), 5)

for (const items of [[{ id: "blue", qty: 1 }, { id: "dark", qty: 1 }, { id: "tin", qty: 1 }], [{ id: "tin", qty: 1 }, { id: "tin", qty: 1 }, { id: "tin", qty: 1 }], [{ id: "dark", qty: 3 }, { id: "blue", qty: 2 }]])
  for (const coupons of [[], ["MISTY10"]]) {
    s = shop(9)
    let paid
    const order = await checkout(s, { customer: "c", items, coupons, pay: async (t) => { paid = t }, now })
    const sum = Math.round(order.lines.reduce((a, l) => a + Math.round(l.amount * 100), 0)) / 100
    assert.equal(order.total, sum, `total ${order.total}, lines ${sum}`)
    assert.equal(paid, order.total)
    assert.deepEqual(Object.keys(order).sort(), ["at", "customer", "lines", "percent", "total"])
  }

assert.equal(discount(["MISTY10", " misty10 "], now), 10, "once per order")
assert.equal(discount(["MISTY10", "nope"], now), 10)
assert.equal(discount([], now), 0)
for (const [code, time, want] of [["BLUE25", "2026-07-01T06:00:00Z", 0], ["BLUE25", "2026-08-15T12:00:00Z", 0], ["BLUE25", "2026-12-23T12:00:00Z", 0], ["BLUE25", "2027-01-05T12:00:00Z", 0], ["BLUE25", "2026-05-31T12:00:00Z", 25], ["BLUE25", "2026-06-30T12:00:00Z", 25], ["BLUE25", "2026-07-01T03:00:00Z", 25], ["MISTY10", "2027-01-01T04:59:00Z", 10], ["MISTY10", "2027-01-01T05:01:00Z", 0]])
  assert.equal(discount([code], new Date(time)), want, `${code} at ${time}`)
assert.equal(discount(["MISTY10", "BLUE25"], new Date("2026-06-01T12:00:00Z")), 35, "different coupons still add up")

const order = (at, customer, total = 5) => ({ at, customer, total, lines: [1] })
assert.equal(exportMonth([order("2026-12-24T02:30:00.000Z", "Ann"), order("2027-01-01T03:00:00.000Z", 'Brown, "Junior"', 12.5), order("2026-12-01T04:00:00.000Z", "Nov"), order("2026-12-01T05:00:00.000Z", "Dec")], "2026-12"),
  'date,customer,lines,total\n2026-12-23,Ann,1,5.00\n2026-12-31,"Brown, ""Junior""",1,12.50\n2026-12-01,Dec,1,5.00\n')
assert.equal(exportMonth([order("2026-12-01T04:00:00.000Z", "Nov")], "2026-11"), "date,customer,lines,total\n2026-11-30,Nov,1,5.00\n")
console.log("ok")
