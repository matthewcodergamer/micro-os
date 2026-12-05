export function orderTotal(items) {
  let total = 0
  for (const item of items) total += item.price * (item.qty ?? 1)
  return Math.round(total * 100) / 100
}
