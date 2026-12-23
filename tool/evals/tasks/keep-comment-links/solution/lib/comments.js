const ESCAPES = { "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" }
const escape = (text) => text.replace(/[&<>"']/g, (c) => ESCAPES[c])

// A comment as HTML: links become clickable, new lines become <br>.
export function renderComment(text) {
  let html = ""
  let last = 0
  for (const match of text.matchAll(/https?:\/\/[^\s<]+/g)) {
    const url = escape(match[0])
    html += escape(text.slice(last, match.index)) + `<a href="${url}">${url}</a>`
    last = match.index + match[0].length
  }
  return (html + escape(text.slice(last))).replace(/\n/g, "<br>")
}
