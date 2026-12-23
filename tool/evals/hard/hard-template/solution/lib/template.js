const ESCAPES = { "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" }

function parse(template) {
  const root = { kids: [] }
  const open = [{ node: root, into: root.kids }]
  const tag = /\{\{\{([^{}]*)\}\}\}|\{\{([^{}]*)\}\}/g
  let at = 0
  for (let m; (m = tag.exec(template)); at = tag.lastIndex) {
    const top = open.at(-1)
    if (m.index > at) top.into.push({ text: template.slice(at, m.index) })
    const line = template.slice(0, m.index).split("\n").length
    const raw = m[1] !== undefined
    const body = (raw ? m[1] : m[2]).trim()
    const block = raw ? null : /^#\s*(\w+)\s+(\S+)$/.exec(body)
    const close = raw ? null : /^\/\s*(\w+)$/.exec(body)
    if (block) {
      if (block[1] !== "if" && block[1] !== "each") throw new Error(`Unknown block ${block[1]} on line ${line}`)
      const node = { kind: block[1], path: block[2], kids: [], other: [], line }
      top.into.push(node)
      open.push({ node, into: node.kids })
    } else if (close) {
      if (!top.node.kind || top.node.kind !== close[1]) throw new Error(`{{/${close[1]}}} closes nothing on line ${line}`)
      open.pop()
    } else if (!raw && body === "else") {
      if (!top.node.kind || top.into === top.node.other) throw new Error(`{{else}} outside a block on line ${line}`)
      top.into = top.node.other
    } else {
      top.into.push({ path: body, raw })
    }
  }
  if (at < template.length) open.at(-1).into.push({ text: template.slice(at) })
  if (open.length > 1) throw new Error(`{{#${open.at(-1).node.kind}}} is never closed, line ${open.at(-1).node.line}`)
  return root.kids
}

const own = (object, key) => object !== null && object !== undefined && Object.hasOwn(Object(object), key)

function look(path, scopes) {
  if (path === "@index") return scopes.findLast((s) => "index" in s)?.index
  const [first, ...rest] = path.split(".")
  let value
  if (first === "this") value = scopes.at(-1).data
  else {
    const scope = scopes.findLast((s) => typeof s.data === "object" && own(s.data, first))
    if (!scope) return undefined
    value = scope.data[first]
  }
  for (const key of rest) {
    if (!own(value, key)) return undefined
    value = value[key]
  }
  return value
}

const print = (kids, scopes) => kids.map((node) => {
  if (node.text !== undefined) return node.text
  const value = look(node.path, scopes)
  if (node.kind === "if") {
    const yes = Array.isArray(value) ? value.length > 0 : Boolean(value)
    return print(yes ? node.kids : node.other, scopes)
  }
  if (node.kind === "each") {
    if (!Array.isArray(value) || !value.length) return print(node.other, scopes)
    return value.map((data, index) => print(node.kids, [...scopes, { data, index }])).join("")
  }
  const text = value === undefined || value === null ? "" : String(value)
  return node.raw ? text : text.replace(/[&<>"']/g, (c) => ESCAPES[c])
}).join("")

export function render(template, data) {
  return print(parse(template), [{ data }])
}
