export class Editor {
  constructor(text = "") {
    this._text = text
  }

  get text() {
    return this._text
  }

  insert(pos, str) {
    this._text = this._text.slice(0, pos) + str + this._text.slice(pos)
  }

  delete(pos, count) {
    this._text = this._text.slice(0, pos) + this._text.slice(pos + count)
  }
}
