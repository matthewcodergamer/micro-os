const cache = new Map()

export async function getUser(id, api) {
  if (cache.has(id)) return cache.get(id)
  const result = api(id)
  cache.set(id, await result.catch((e) => e))
  return cache.get(id)
}

export function clear() {
  cache.clear()
}
