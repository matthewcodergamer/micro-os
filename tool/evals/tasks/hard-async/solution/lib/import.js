const TRIES = 3

async function readOrder(source, id, signal) {
  for (let left = TRIES; ; left--) {
    signal?.throwIfAborted()
    try {
      return await source.read(id)
    } catch (error) {
      if (!error?.retry || left <= 1) throw error
    }
  }
}

function total(order) {
  return order.lines.reduce((sum, line) => sum + line.cents * line.count, 0)
}

export async function runImport({ source, sink, limit = 3, signal }) {
  let report
  try {
    signal?.throwIfAborted()
    const ids = await source.list()
    const orders = new Array(ids.length)
    const failed = []
    let next = 0
    async function worker() {
      while (next < ids.length && !signal?.aborted) {
        const index = next++
        const id = ids[index]
        let order
        try {
          order = await readOrder(source, id, signal)
        } catch {
          failed.push(id)
          continue
        }
        orders[index] = { id, customer: order.customer, cents: total(order) }
      }
    }
    const results = await Promise.allSettled(Array.from({ length: Math.min(limit, ids.length) }, worker))
    const broken = results.find((result) => result.status === "rejected")
    if (broken) throw broken.reason
    signal?.throwIfAborted()
    const read = orders.filter(Boolean)
    report = { orders: read, failed, cents: read.reduce((sum, order) => sum + order.cents, 0) }
    await sink.write(report)
  } catch (error) {
    // The first error counts, whatever closing says.
    try { await source.close() } catch {}
    throw error
  }
  await source.close()
  return report
}
