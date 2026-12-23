// The database, as far as this shop is concerned. Every call takes a moment.
const pause = () => new Promise((r) => setTimeout(r, 1))

export class Store {
  constructor(products) {
    this.products = new Map(products.map((p) => [p.id, { ...p }]))
    this.orders = []
  }

  async product(id) {
    await pause()
    const p = this.products.get(id)
    return p && { ...p }
  }

  async setStock(id, stock) {
    await pause()
    this.products.get(id).stock = stock
  }

  async saveOrder(order) {
    await pause()
    this.orders.push(order)
    return order
  }
}
