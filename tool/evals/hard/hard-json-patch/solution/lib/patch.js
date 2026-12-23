const isObject = (v) => v !== null && typeof v === "object"
const has = (o, k) => Object.prototype.hasOwnProperty.call(o, k)

function parse(pointer) {
  if (typeof pointer !== "string") throw new Error("a pointer must be a string")
  if (pointer === "") return []
  if (pointer[0] !== "/") throw new Error(`invalid pointer ${pointer}`)
  if (/~(?![01])/.test(pointer)) throw new Error(`invalid escape in ${pointer}`)
  return pointer.slice(1).split("/").map((t) => t.replace(/~1/g, "/").replace(/~0/g, "~"))
}
function index(array, token, end) {
  if (!/^(0|[1-9]\d*)$/.test(token)) throw new Error(`invalid index ${token}`)
  const i = Number(token)
  if (i > (end ? array.length : array.length - 1)) throw new Error(`index ${token} is out of bounds`)
  return i
}
function get(doc, path) {
  let at = doc
  for (const token of path) {
    if (Array.isArray(at)) at = at[index(at, token, false)]
    else if (isObject(at) && has(at, token)) at = at[token]
    else throw new Error(`no such value: /${path.join("/")}`)
  }
  return at
}
const put = (o, k, value) => Object.defineProperty(o, k, { value, writable: true, enumerable: true, configurable: true })
function add(doc, path, value) {
  if (!path.length) return value
  const parent = get(doc, path.slice(0, -1)), key = path.at(-1)
  if (Array.isArray(parent)) parent.splice(key === "-" ? parent.length : index(parent, key, true), 0, value)
  else if (isObject(parent)) put(parent, key, value)
  else throw new Error("cannot add to a plain value")
  return doc
}
function remove(doc, path) {
  if (!path.length) return undefined
  get(doc, path)
  const parent = get(doc, path.slice(0, -1)), key = path.at(-1)
  if (Array.isArray(parent)) parent.splice(index(parent, key, false), 1)
  else delete parent[key]
  return doc
}
function equal(a, b) {
  if (a === b) return true
  if (!isObject(a) || !isObject(b) || Array.isArray(a) !== Array.isArray(b)) return false
  if (Array.isArray(a)) return a.length === b.length && a.every((v, i) => equal(v, b[i]))
  const keys = Object.keys(a)
  return keys.length === Object.keys(b).length && keys.every((k) => has(b, k) && equal(a[k], b[k]))
}

export function applyPatch(doc, patch) {
  if (!Array.isArray(patch)) throw new Error("a patch is an array")
  let now = structuredClone(doc)
  for (const op of patch) {
    if (!isObject(op)) throw new Error("an operation is an object")
    const path = parse(op.path)
    const value = () => {
      if (!has(op, "value") || op.value === undefined) throw new Error(`${op.op} needs a value`)
      return structuredClone(op.value)
    }
    if (op.op === "add") now = add(now, path, value())
    else if (op.op === "remove") now = remove(now, path)
    else if (op.op === "replace") {
      const next = value()
      get(now, path)
      if (!path.length) now = next
      else {
        const parent = get(now, path.slice(0, -1)), key = path.at(-1)
        if (Array.isArray(parent)) parent[Number(key)] = next
        else put(parent, key, next)
      }
    } else if (op.op === "move") {
      const from = parse(op.from)
      if (path.length > from.length && from.every((t, i) => t === path[i])) throw new Error("cannot move a value into itself")
      const moved = get(now, from)
      if (op.from !== op.path) now = add(remove(now, from), path, moved)
    } else if (op.op === "copy") now = add(now, path, structuredClone(get(now, parse(op.from))))
    else if (op.op === "test") {
      if (!equal(get(now, path), value())) throw new Error(`test failed at ${op.path}`)
    } else throw new Error(`unknown operation ${op.op}`)
  }
  return now
}
