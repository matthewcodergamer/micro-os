const cache = new Map()

export function getUser(id, api) {
  if (cache.has(id)) return cache.get(id)
  const pending = Promise.resolve()
    .then(() => api(id))
    .catch((error) => {
      cache.delete(id)
      throw error
    })
  cache.set(id, pending)
  return pending
}

export function clear() {
  cache.clear()
}
