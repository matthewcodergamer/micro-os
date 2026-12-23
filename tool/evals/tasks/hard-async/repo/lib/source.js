// Where the orders come from: a file with { "orders": { id: {...} } }.
import fs from "node:fs"

export function openSource(path, callback) {
  fs.readFile(path, "utf8", (error, text) => {
    if (error) return callback(error)
    let data
    try {
      data = JSON.parse(text)
    } catch (error) {
      return callback(error)
    }
    let closed = false
    callback(null, {
      list(callback) {
        setImmediate(() => callback(null, Object.keys(data.orders)))
      },
      read(id, callback) {
        setImmediate(() => {
          if (closed) return callback(new Error("the source is closed"))
          const order = data.orders[id]
          if (!order || order.broken) return callback(new Error(`order ${id} cannot be read`))
          callback(null, order)
        })
      },
      close(callback) {
        closed = true
        setImmediate(callback)
      },
    })
  })
}
