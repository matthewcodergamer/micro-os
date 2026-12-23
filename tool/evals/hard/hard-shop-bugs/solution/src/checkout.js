import { release, reserve } from "./stock.js"
import { discount } from "./coupons.js"

const cents = (n) => Math.round(n * 100) / 100

// Buys [items] ({ id, qty }) for [customer]. [pay] charges the total and
// throws when the card is refused.
export async function checkout(store, { customer, items, coupons = [], pay, now = new Date() }) {
  await reserve(store, items)
  try {
    const percent = discount(coupons, now)
    const lines = []
    let total = 0
    for (const { id, qty } of items) {
      const { name, price } = await store.product(id)
      const amount = cents(price * qty * (1 - percent / 100))
      lines.push({ id, name, qty, amount })
      total = cents(total + amount)
    }
    await pay(total)
    return await store.saveOrder({ customer, lines, total, percent, at: now.toISOString() })
  } catch (e) {
    await release(store, items)
    throw e
  }
}
