// Takes bags off the shelf while a customer pays.
export async function reserve(store, items) {
  for (const { id, qty } of items) {
    const product = await store.product(id)
    if (!product) throw new Error(`unknown product ${id}`)
    if (product.stock < qty) throw new Error(`sold out: ${id}`)
    await store.setStock(id, product.stock - qty)
  }
}

export async function release(store, items) {
  for (const { id, qty } of items) {
    const product = await store.product(id)
    await store.setStock(id, product.stock + qty)
  }
}
