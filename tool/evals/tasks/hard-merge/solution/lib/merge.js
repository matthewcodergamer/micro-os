// The changes from [a] to [b] as { from, to, lines }: a[from..to) became lines.
function changes(a, b) {
  let start = 0
  while (start < a.length && start < b.length && a[start] === b[start]) start++
  let endA = a.length, endB = b.length
  while (endA > start && endB > start && a[endA - 1] === b[endB - 1]) { endA--; endB-- }
  const n = endA - start, m = endB - start
  const width = m + 1
  const table = new Uint16Array((n + 1) * width)
  for (let i = n - 1; i >= 0; i--) for (let j = m - 1; j >= 0; j--)
    table[i * width + j] = a[start + i] === b[start + j] ? table[(i + 1) * width + j + 1] + 1 : Math.max(table[(i + 1) * width + j], table[i * width + j + 1])
  const out = []
  let i = 0, j = 0
  while (i < n || j < m) {
    if (i < n && j < m && a[start + i] === b[start + j]) { i++; j++; continue }
    const from = i, fromB = j
    while ((i < n || j < m) && !(i < n && j < m && a[start + i] === b[start + j])) {
      if (j >= m || (i < n && table[(i + 1) * width + j] >= table[i * width + j + 1])) i++
      else j++
    }
    out.push({ from: start + from, to: start + i, lines: b.slice(start + fromB, start + j) })
  }
  return out
}
const same = (x, y) => x.length === y.length && x.every((line, i) => line === y[i])
const touch = (x, y) => (x.from < y.to && y.from < x.to) || (x.from === x.to && y.from === y.to && x.from === y.from) ||
  (x.from === x.to && y.from < x.from && x.from < y.to) || (y.from === y.to && x.from < y.from && y.from < x.to)

export function merge(base, mine, theirs) {
  const all = [...changes(base, mine).map((c) => ({ ...c, side: 0 })), ...changes(base, theirs).map((c) => ({ ...c, side: 1 }))]
    .sort((x, y) => x.from - y.from || x.to - y.to || x.side - y.side)
  const groups = []
  for (const change of all) {
    const group = groups.findLast((g) => g.items.some((c) => c.side !== change.side && touch(c, change)))
    if (group) { group.items.push(change); group.from = Math.min(group.from, change.from); group.to = Math.max(group.to, change.to) }
    else groups.push({ from: change.from, to: change.to, items: [change] })
  }
  groups.sort((x, y) => x.from - y.from || x.to - y.to)
  const lines = []
  let conflicts = 0, at = 0
  const version = (group, side) => {
    const out = []
    let i = group.from
    for (const c of group.items.filter((c) => c.side === side)) { out.push(...base.slice(i, c.from), ...c.lines); i = c.to }
    return [...out, ...base.slice(i, group.to)]
  }
  for (const group of groups) {
    lines.push(...base.slice(at, group.from))
    const a = version(group, 0), b = version(group, 1)
    const sides = new Set(group.items.map((c) => c.side))
    if (sides.size === 1) lines.push(...version(group, group.items[0].side))
    else if (same(a, b)) lines.push(...a)
    else { conflicts++; lines.push("<<<<<<< mine", ...a, "=======", ...b, ">>>>>>> theirs") }
    at = Math.max(at, group.to)
  }
  lines.push(...base.slice(at))
  return { lines, conflicts }
}
