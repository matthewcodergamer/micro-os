import { reserve } from "./stock.js"
import { discount } from "./coupons.js"

const cents = (n) => Math.round(n * 100) / 100

// Buys [items] ({ id, qty }) for [customer]. [pay] charges the total and
// throws when the card is refused.
export async function checkout(store, { customer, items, coupons = [], pay, now = new Date() }) {
  await reserve(store, items)
  const percent = discount(coupons, now)
  const lines = []
  let total = 0
  for (const { id, qty } of items) {
    const { name, price } = await store.product(id)
    const amount = price * qty * (1 - percent / 100)
    lines.push({ id, name, qty, amount: cents(amount) })
    total += amount
  }
  total = cents(total)
  await pay(total)
  return store.saveOrder({ customer, lines, total, percent, at: now.toISOString() })
}
