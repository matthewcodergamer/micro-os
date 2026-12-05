export class Editor {
  constructor(text = "") {
    this._text = text
    this._undo = []
    this._redo = []
  }

  get text() {
    return this._text
  }

  _apply(op, record = true) {
    if (op.type === "insert") this._text = this._text.slice(0, op.pos) + op.str + this._text.slice(op.pos)
    else this._text = this._text.slice(0, op.pos) + this._text.slice(op.pos + op.str.length)
    if (record) this._redo = []
  }

  insert(pos, str) {
    const last = this._undo[this._undo.length - 1]
    if (str.length === 1 && last && last.type === "insert" && last.typing && last.pos + last.str.length === pos) {
      this._apply({ type: "insert", pos, str })
      last.str += str
      return
    }
    this._apply({ type: "insert", pos, str })
    this._undo.push({ type: "insert", pos, str, typing: str.length === 1 })
  }

  delete(pos, count) {
    const str = this._text.slice(pos, pos + count)
    this._apply({ type: "delete", pos, str })
    this._undo.push({ type: "delete", pos, str })
  }

  undo() {
    const op = this._undo.pop()
    if (!op) return false
    this._apply(op.type === "insert" ? { type: "delete", pos: op.pos, str: op.str } : { type: "insert", pos: op.pos, str: op.str }, false)
    this._redo.push(op)
    return true
  }

  redo() {
    const op = this._redo.pop()
    if (!op) return false
    this._apply(op, false)
    this._undo.push({ ...op, typing: false })
    return true
  }
}
