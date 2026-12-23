const NUM = "0|[1-9]\\d*", ID = "(?:0|[1-9]\\d*|\\d*[a-zA-Z-][0-9a-zA-Z-]*)"
const FULL = new RegExp(`^v?(${NUM})\\.(${NUM})\\.(${NUM})(?:-(${ID}(?:\\.${ID})*))?(?:\\+[0-9A-Za-z-]+(?:\\.[0-9A-Za-z-]+)*)?$`)
const X = `${NUM}|x|X|\\*`
const PART = new RegExp(`^[v=\\s]*(${X})(?:\\.(${X})(?:\\.(${X})(?:-(${ID}(?:\\.${ID})*))?(?:\\+[0-9A-Za-z.-]+)?)?)?$`)

function parse(text) {
  const m = typeof text === "string" && text.trim().match(FULL)
  return m && { n: [+m[1], +m[2], +m[3]], pre: m[4] ? m[4].split(".") : [] }
}
function comparePre(a, b) {
  if (!a.length || !b.length) return (a.length ? 0 : 1) - (b.length ? 0 : 1)
  for (let i = 0; ; i++) {
    if (a[i] === undefined || b[i] === undefined) return (a[i] === undefined ? 0 : 1) - (b[i] === undefined ? 0 : 1)
    if (a[i] === b[i]) continue
    const na = /^\d+$/.test(a[i]), nb = /^\d+$/.test(b[i])
    if (na && nb) return +a[i] - +b[i]
    if (na !== nb) return na ? -1 : 1
    return a[i] < b[i] ? -1 : 1
  }
}
const compare = (a, b) => a.n[0] - b.n[0] || a.n[1] - b.n[1] || a.n[2] - b.n[2] || comparePre(a.pre, b.pre)
const at = (a, b, c, pre = []) => ({ n: [a, b, c], pre })

function partial(text) {
  const m = text.match(PART)
  if (!m) return null
  const n = []
  for (const t of [m[1], m[2], m[3]]) { if (t === undefined || /[xX*]/.test(t)) break; n.push(+t) }
  return { n, pre: n.length === 3 && m[4] ? m[4].split(".") : [] }
}
const low = (p) => at(p.n[0] ?? 0, p.n[1] ?? 0, p.n[2] ?? 0, p.pre)
const after = (p) => (p.n.length === 1 ? at(p.n[0] + 1, 0, 0, ["0"]) : at(p.n[0], p.n[1] + 1, 0, ["0"]))
const ANY = [], NONE = [["<", at(0, 0, 0, ["0"])]]

function comparator(op, text) {
  const p = partial(text)
  if (!p) return null
  const k = p.n.length, [a, b, c] = p.n
  if (op === "^") {
    if (!k) return ANY
    const end = a > 0 || k === 1 ? at(a + 1, 0, 0, ["0"]) : b > 0 || k === 2 ? at(0, b + 1, 0, ["0"]) : at(0, 0, c + 1, ["0"])
    return [[">=", low(p)], ["<", end]]
  }
  if (op === "~") return !k ? ANY : [[">=", low(p)], ["<", k === 1 ? after(p) : at(a, b + 1, 0, ["0"])]]
  if (k === 3) return [[op || "=", low(p)]]
  if (!k) return op === ">" || op === "<" ? NONE : ANY
  if (op === ">") return [[">=", k === 1 ? at(a + 1, 0, 0) : at(a, b + 1, 0)]]
  if (op === "<=") return [["<", after(p)]]
  if (op === "<") return [["<", at(a, b ?? 0, 0, ["0"])]]
  if (op === ">=") return [[">=", low(p)]]
  return [[">=", low(p)], ["<", after(p)]]
}
function set(text) {
  text = text.trim()
  const hyphen = text.match(/^(\S+)\s+-\s+(\S+)$/)
  if (hyphen) {
    const a = partial(hyphen[1]), b = partial(hyphen[2])
    if (!a || !b) return null
    return [...(a.n.length ? [[">=", low(a)]] : []), ...(!b.n.length ? [] : b.n.length === 3 ? [["<=", low(b)]] : [["<", after(b)]])]
  }
  const all = []
  for (const word of text.replace(/(>=|<=|>|<|=|~>|~|\^)\s+/g, "$1").split(/\s+/).filter(Boolean)) {
    const [, op, rest] = word.match(/^(>=|<=|>|<|=|~>|~|\^)?(.*)$/)
    const one = comparator(op === "~>" ? "~" : op === "=" ? "" : op, rest)
    if (!one) return null
    all.push(...one)
  }
  return all
}
const TEST = { "=": (c) => c === 0, ">": (c) => c > 0, "<": (c) => c < 0, ">=": (c) => c >= 0, "<=": (c) => c <= 0 }

export function satisfies(version, range) {
  const v = parse(version)
  if (!v || typeof range !== "string") return false
  const sets = range.split("||").map(set)
  if (sets.includes(null)) return false
  return sets.some((all) => all.every(([op, c]) => TEST[op](compare(v, c))) &&
    (!v.pre.length || all.some(([, c]) => c.pre.length && c.n.every((x, i) => x === v.n[i]))))
}
