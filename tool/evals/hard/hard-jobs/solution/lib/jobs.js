export async function runJobs(jobs, { limit = 4, signal } = {}) {
  if (!Number.isInteger(limit) || limit < 1) throw new RangeError(`limit must be a whole number of at least 1, not ${limit}`)
  const byId = new Map()
  for (const job of jobs) {
    if (byId.has(job.id)) throw new Error(`duplicate job ${job.id}`)
    byId.set(job.id, job)
  }
  for (const { id, needs = [] } of jobs) for (const need of needs) if (!byId.has(need)) throw new Error(`${id} needs ${need}, which is not in the list`)
  const waiting = new Map(jobs.map(({ id, needs = [] }) => [id, new Set(needs)]))
  for (let found = true; found;) {
    found = false
    for (const [id, needs] of waiting) if (![...needs].some((n) => waiting.has(n))) { waiting.delete(id); found = true }
  }
  if (waiting.size) {
    const path = [waiting.keys().next().value]
    for (;;) {
      const next = [...waiting.get(path.at(-1))].find((n) => waiting.has(n))
      if (path.includes(next)) throw new Error(`cycle: ${[...path.slice(path.indexOf(next)), next].join(" -> ")}`)
      path.push(next)
    }
  }

  const state = new Map()
  let running = 0
  await new Promise((resolve) => {
    const pump = () => {
      for (let changed = true; changed;) {
        changed = false
        for (const { id, needs = [] } of jobs) if (!state.has(id) && needs.some((n) => ["failed", "skipped"].includes(state.get(n)?.status))) {
          state.set(id, { status: "skipped" })
          changed = true
        }
      }
      for (const job of jobs) {
        if (running >= limit || signal?.aborted) break
        if (state.has(job.id) || !(job.needs ?? []).every((n) => state.get(n)?.status === "done")) continue
        state.set(job.id, { status: "running" })
        running++
        const results = Object.fromEntries((job.needs ?? []).map((n) => [n, state.get(n).value]))
        const finish = (result) => { state.set(job.id, result); running--; pump() }
        new Promise((done) => done(job.run(results))).then((value) => finish({ status: "done", value }), (error) => finish({ status: "failed", error }))
      }
      if (!running) resolve()
    }
    pump()
  })
  return Object.fromEntries(jobs.map(({ id }) => [id, state.get(id) ?? { status: "skipped" }]))
}
