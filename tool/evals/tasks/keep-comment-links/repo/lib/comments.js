// A comment as HTML: links become clickable, new lines become <br>.
export function renderComment(text) {
  return text
    .replace(/https?:\/\/[^\s<]+/g, (url) => `<a href="${url}">${url}</a>`)
    .replace(/\n/g, "<br>")
}
