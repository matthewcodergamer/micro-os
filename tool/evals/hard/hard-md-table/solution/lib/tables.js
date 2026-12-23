const graphemes = new Intl.Segmenter("en", { granularity: "grapheme" })

const wide = (c) =>
  (c >= 0x1100 && c <= 0x115f) || (c >= 0x2e80 && c <= 0x303e) || (c >= 0x3041 && c <= 0x33ff) ||
  (c >= 0x3400 && c <= 0x4dbf) || (c >= 0x4e00 && c <= 0x9fff) || (c >= 0xa000 && c <= 0xa4cf) ||
  (c >= 0xa960 && c <= 0xa97f) || (c >= 0xac00 && c <= 0xd7a3) || (c >= 0xf900 && c <= 0xfaff) ||
  (c >= 0xfe30 && c <= 0xfe6f) || (c >= 0xff00 && c <= 0xff60) || (c >= 0xffe0 && c <= 0xffe6) ||
  (c >= 0x1f300 && c <= 0x1f64f) || (c >= 0x1f900 && c <= 0x1f9ff) || (c >= 0x20000 && c <= 0x3fffd)

export function width(text) {
  let total = 0
  for (const { segment } of graphemes.segment(text)) {
    if (/\p{Emoji_Presentation}|\p{Extended_Pictographic}\u{fe0f}|[\d#*]\u{fe0f}?\u{20e3}/u.test(segment)) total += 2
    else {
      let widest = 0
      for (const char of segment) {
        if (/[\p{M}\p{Cf}\u{fe00}-\u{fe0f}]/u.test(char)) continue
        widest = Math.max(widest, wide(char.codePointAt(0)) ? 2 : 1)
      }
      total += widest
    }
  }
  return total
}

function cells(line) {
  const parts = [""]
  const text = line.trim()
  for (let i = 0; i < text.length; i++) {
    if (text[i] === "\\" && text[i + 1] === "|") {
      parts[parts.length - 1] += "\\|"
      i++
    } else if (text[i] === "|") parts.push("")
    else parts[parts.length - 1] += text[i]
  }
  const hasPipe = parts.length > 1
  if (hasPipe && text[0] === "|") parts.shift()
  if (parts.length > 1 && parts.at(-1) === "") parts.pop()
  return { hasPipe, cells: parts.map((part) => part.trim()) }
}

function pad(cell, size, align) {
  const space = size - width(cell)
  const left = align === "right" ? space : align === "center" ? Math.floor(space / 2) : 0
  return " ".repeat(left) + cell + " ".repeat(space - left)
}

export function formatTables(markdown) {
  const pieces = markdown.split(/(\r?\n)/) // line, ending, line, ending ... line
  const lines = pieces.filter((_, i) => i % 2 === 0)
  let fence = null
  for (let i = 0; i < lines.length; i++) {
    const mark = lines[i].match(/^ {0,3}(`{3,}|~{3,})(.*)$/)
    if (fence) {
      if (mark && mark[1][0] === fence[0] && mark[1].length >= fence.length && !mark[2].trim()) fence = null
      continue
    }
    if (mark && !(mark[1][0] === "`" && mark[2].includes("`"))) {
      fence = mark[1]
      continue
    }
    const indent = lines[i].match(/^ {0,3}(?=[^ \t])/)
    if (!indent || i + 1 >= lines.length) continue
    const header = cells(lines[i])
    const rule = cells(lines[i + 1])
    if (!header.hasPipe || !rule.hasPipe || /^ {4}/.test(lines[i + 1])) continue
    if (header.cells.length !== rule.cells.length || !rule.cells.every((cell) => /^:?-+:?$/.test(cell))) continue
    const rows = [header.cells]
    let end = i + 2
    for (; end < lines.length && lines[end].trim(); end++) {
      const row = cells(lines[end])
      if (!row.hasPipe && !lines[end].includes("|")) break
      rows.push(header.cells.map((_, k) => row.cells[k] ?? ""))
    }
    const aligns = rule.cells.map((cell) => {
      const left = cell.startsWith(":"), right = cell.endsWith(":")
      return left && right ? "center" : right ? "right" : "left"
    })
    const sizes = header.cells.map((_, k) => Math.max(3, ...rows.map((row) => width(row[k]))))
    const print = (row) => `${indent[0]}| ${row.join(" | ")} |`
    const out = rows.map((row) => print(row.map((cell, k) => pad(cell, sizes[k], aligns[k]))))
    out.splice(1, 0, print(rule.cells.map((cell, k) => (cell.startsWith(":") ? ":" : "-") + "-".repeat(sizes[k] - 2) + (cell.length > 1 && cell.endsWith(":") ? ":" : "-"))))
    out.forEach((line, k) => { lines[i + k] = line })
    i = end - 1
  }
  return pieces.map((piece, i) => (i % 2 ? piece : lines[i / 2])).join("")
}
