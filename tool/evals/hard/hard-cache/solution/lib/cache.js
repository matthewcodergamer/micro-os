export function createCache({ max = Infinity, ttl, now = Date.now } = {}) {
  const entries = new Map() // least recently used first
  const loading = new Map() // key -> the running load, forgotten when the key changes

  const live = (entry) => entry !== undefined && !(now() >= entry.expires)
  function find(key) {
    const entry = entries.get(key)
    if (live(entry)) return entry
    if (entry) entries.delete(key)
  }
  function use(key, entry) {
    entries.delete(key)
    entries.set(key, entry)
  }
  function sweep() {
    for (const [key, entry] of entries) if (!live(entry)) entries.delete(key)
  }
  function store(key, value, life = ttl) {
    if (!find(key) && entries.size >= max) {
      sweep()
      while (entries.size >= max && entries.size) entries.delete(entries.keys().next().value)
    }
    if (max < 1) return
    use(key, { value, expires: life === undefined || life === null ? Infinity : now() + life })
  }

  return {
    set(key, value, life) {
      loading.delete(key)
      store(key, value, life)
      return this
    },
    get(key) {
      const entry = find(key)
      if (entry) use(key, entry)
      return entry?.value
    },
    peek: (key) => find(key)?.value,
    has: (key) => find(key) !== undefined,
    delete(key) {
      loading.delete(key)
      const had = find(key) !== undefined
      entries.delete(key)
      return had
    },
    clear() {
      loading.clear()
      entries.clear()
    },
    get size() {
      sweep()
      return entries.size
    },
    keys() {
      sweep()
      return [...entries.keys()]
    },
    load(key, fn, life) {
      const entry = find(key)
      if (entry) {
        use(key, entry)
        return Promise.resolve(entry.value)
      }
      if (loading.has(key)) return loading.get(key)
      const run = (async () => fn(key))().then(
        (value) => {
          if (loading.get(key) === run) {
            loading.delete(key)
            store(key, value, life)
          }
          return value
        },
        (error) => {
          if (loading.get(key) === run) loading.delete(key)
          throw error
        },
      )
      loading.set(key, run)
      return run
    },
  }
}
