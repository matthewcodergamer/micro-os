export function orderTotal(order) {
  const items = order.items.reduce((sum, item) => sum + item.price * item.qty, 0)
  return Math.round((items + (order.shipping || 0)) * 100) / 100
}

export function receipt(order) {
  const name = order.customer ? order.customer.name : "Guest"
  return `${name}: $${orderTotal(order).toFixed(2)}`
}
