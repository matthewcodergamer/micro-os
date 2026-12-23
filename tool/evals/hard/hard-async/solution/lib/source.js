// Where the orders come from: a file with { "orders": { id: {...} } }.
import fs from "node:fs/promises"

export async function openSource(path) {
  const data = JSON.parse(await fs.readFile(path, "utf8"))
  let closed = false
  return {
    async list() {
      return Object.keys(data.orders)
    },
    async read(id) {
      if (closed) throw new Error("the source is closed")
      const order = data.orders[id]
      if (!order || order.broken) throw new Error(`order ${id} cannot be read`)
      return order
    },
    async close() {
      closed = true
    },
  }
}
