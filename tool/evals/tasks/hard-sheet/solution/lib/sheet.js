class Fault extends Error {}
const fault = (name) => { throw new Fault(name) }
const ERRORS = new Set(["#DIV/0!", "#VALUE!", "#CYCLE!", "#ERROR!"])
const LISTS = new Set(["SUM", "AVERAGE", "MIN", "MAX", "COUNT"])
const NUMBER = /^\s*[+-]?(\d+\.?\d*|\.\d+)(e[+-]?\d+)?\s*$/i

const column = (letters) => [...letters].reduce((n, c) => n * 26 + c.charCodeAt(0) - 64, 0)
const letters = (n) => (n ? letters(Math.floor((n - 1) / 26)) + String.fromCharCode(65 + ((n - 1) % 26)) : "")

function parse(text) {
  const tokens = []
  const re = /\s*(?:((?:\d+\.?\d*|\.\d+)(?:e[+-]?\d+)?)|"((?:[^"]|"")*)"|([a-z]{1,2}[1-9]\d{0,2})(?![a-z0-9])|([a-z]+)(?=\s*\()|(<>|<=|>=|[-+*/^&=<>(),:]))/giy
  while (re.lastIndex < text.trimEnd().length) {
    const m = re.exec(text)
    if (!m) fault("#ERROR!")
    tokens.push(m[1] ? { n: Number(m[1]) } : m[2] !== undefined ? { s: m[2].replace(/""/g, '"') } : m[3] ? { cell: m[3].toUpperCase() } : m[4] ? { name: m[4].toUpperCase() } : { op: m[5] })
  }
  let i = 0
  const uses = new Set()
  const is = (...ops) => ops.includes(tokens[i]?.op)
  const need = (op) => { if (!is(op)) fault("#ERROR!"); i++ }
  const binary = (next, ...ops) => () => {
    let left = next()
    while (is(...ops)) { const op = tokens[i++].op; left = { op, left, right: next() } }
    return left
  }
  function unary() {
    if (is("-")) { i++; return { neg: unary() } }
    if (is("+")) { i++; return { plus: unary() } }
    const t = tokens[i++]
    if (!t) fault("#ERROR!")
    if (t.n !== undefined || t.s !== undefined) return t
    if (t.cell) { uses.add(t.cell); return t }
    if (t.op === "(") { const inner = compare(); need(")"); return inner }
    if (!t.name) fault("#ERROR!")
    need("(")
    const args = []
    if (!is(")")) for (;;) {
      if (LISTS.has(t.name) && tokens[i]?.cell && tokens[i + 1]?.op === ":" && tokens[i + 2]?.cell) {
        const [a, b] = [tokens[i].cell, tokens[i + 2].cell].map((c) => { const [, l, r] = c.match(/([A-Z]+)(\d+)/); return [column(l), Number(r)] })
        const range = []
        for (let r = Math.min(a[1], b[1]); r <= Math.max(a[1], b[1]); r++) for (let c = Math.min(a[0], b[0]); c <= Math.max(a[0], b[0]); c++) { range.push(letters(c) + r); uses.add(letters(c) + r) }
        args.push({ range })
        i += 3
      } else args.push(compare())
      if (is(",")) i++
      else break
    }
    need(")")
    if (t.name === "IF" ? args.length !== 3 : !LISTS.has(t.name) || !args.length) fault("#ERROR!")
    return { call: t.name, args }
  }
  const power = binary(unary, "^"), times = binary(power, "*", "/"), plus = binary(times, "+", "-"), join = binary(plus, "&")
  const compare = binary(join, "=", "<>", "<", "<=", ">", ">=")
  const tree = compare()
  if (i < tokens.length) fault("#ERROR!")
  return { tree, uses }
}

const number = (v) => {
  if (v === null) return 0
  if (typeof v === "number") return v
  return NUMBER.test(v) ? Number(v) : fault("#VALUE!")
}
const finite = (n) => (Number.isFinite(n) ? n : fault("#VALUE!"))

export class Sheet {
  #cells = new Map()
  #values = null

  set(cell, text) {
    const id = String(cell).toUpperCase()
    text = String(text)
    if (text === "") this.#cells.delete(id)
    else if (text.startsWith("=")) {
      try { this.#cells.set(id, parse(text.slice(1))) } catch (e) {
        if (!(e instanceof Fault)) throw e
        this.#cells.set(id, { value: e.message })
      }
    } else this.#cells.set(id, { value: NUMBER.test(text) ? Number(text) : text, plain: !NUMBER.test(text) })
    this.#values = null
  }

  get(cell) {
    this.#values ??= this.#calculate()
    return this.#values.get(String(cell).toUpperCase())?.value ?? null
  }

  #calculate() {
    // Cells whose needs are known go first; what is left is on or behind a cycle.
    const values = new Map(), waiting = new Map(), users = new Map(), ready = []
    for (const [id, cell] of this.#cells) {
      const uses = [...(cell.uses ?? [])].filter((u) => this.#cells.has(u))
      waiting.set(id, uses.length)
      for (const u of uses) users.has(u) ? users.get(u).push(id) : users.set(u, [id])
      if (!uses.length) ready.push(id)
    }
    for (const id of ready) {
      const cell = this.#cells.get(id)
      let value = cell.value, error = !cell.plain && ERRORS.has(value)
      if (cell.tree) try {
        value = this.#evaluate(cell.tree, values)
        value ??= 0
      } catch (e) {
        if (!(e instanceof Fault)) throw e
        value = e.message
        error = true
      }
      values.set(id, { value, error })
      for (const u of users.get(id) ?? []) { waiting.set(u, waiting.get(u) - 1); if (!waiting.get(u)) ready.push(u) }
    }
    for (const id of this.#cells.keys()) if (!values.has(id)) values.set(id, { value: "#CYCLE!", error: true })
    return values
  }

  #evaluate(node, values) {
    const read = (id) => { const found = values.get(id); return found?.error ? fault(found.value) : found?.value ?? null }
    const run = (n) => {
      if (n.n !== undefined) return n.n
      if (n.s !== undefined) return n.s
      if (n.cell) return read(n.cell)
      if (n.neg) return -number(run(n.neg))
      if (n.plus) return run(n.plus)
      if (n.call === "IF") return run(number(run(n.args[0])) ? n.args[1] : n.args[2])
      if (n.call) {
        const list = n.args.flatMap((a) => (a.range ? a.range.map(read).filter((v) => typeof v === "number") : [number(run(a))]))
        const sum = list.reduce((x, y) => x + y, 0)
        if (n.call === "COUNT") return list.length
        if (n.call === "SUM") return sum
        if (!list.length) return n.call === "AVERAGE" ? fault("#DIV/0!") : 0
        if (n.call === "AVERAGE") return sum / list.length
        return list.reduce((x, y) => (n.call === "MIN" ? Math.min(x, y) : Math.max(x, y)))
      }
      const a = run(n.left), b = run(n.right)
      if (n.op === "&") return String(a ?? "") + String(b ?? "")
      if (["=", "<>", "<", "<=", ">", ">="].includes(n.op)) {
        const text = typeof a === "string" || typeof b === "string"
        let c
        if (text && typeof (a ?? "") === "string" && typeof (b ?? "") === "string") { const x = (a ?? "").toLowerCase(), y = (b ?? "").toLowerCase(); c = x < y ? -1 : x > y ? 1 : 0 }
        else if (text) c = typeof a === "string" ? 1 : -1
        else c = (a ?? 0) - (b ?? 0)
        return Number({ "=": c === 0, "<>": c !== 0, "<": c < 0, "<=": c <= 0, ">": c > 0, ">=": c >= 0 }[n.op])
      }
      const x = number(a), y = number(b)
      if (n.op === "/") return y === 0 ? fault("#DIV/0!") : x / y
      return finite(n.op === "+" ? x + y : n.op === "-" ? x - y : n.op === "*" ? x * y : x ** y)
    }
    return run(node)
  }
}
