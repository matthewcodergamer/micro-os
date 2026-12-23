// Reading and writing the stock are two calls: one customer at a time, or
// two of them read the same number.
const queues = new WeakMap()

function oneAtATime(store, work) {
  const run = (queues.get(store) ?? Promise.resolve()).then(work)
  queues.set(store, run.catch(() => {}))
  return run
}

// Takes bags off the shelf while a customer pays: all of them, or none.
export function reserve(store, items) {
  return oneAtATime(store, async () => {
    const taken = []
    try {
      for (const { id, qty } of items) {
        const product = await store.product(id)
        if (!product) throw new Error(`unknown product ${id}`)
        if (product.stock < qty) throw new Error(`sold out: ${id}`)
        await store.setStock(id, product.stock - qty)
        taken.push({ id, qty })
      }
    } catch (e) {
      await putBack(store, taken)
      throw e
    }
  })
}

export function release(store, items) {
  return oneAtATime(store, () => putBack(store, items))
}

async function putBack(store, items) {
  for (const { id, qty } of items) {
    const product = await store.product(id)
    await store.setStock(id, product.stock + qty)
  }
}
