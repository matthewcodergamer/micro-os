import path from "node:path"
import { pathToFileURL } from "node:url"
const { formatTables } = await import(pathToFileURL(path.join(process.argv[2], "lib/tables.js")).href)
const problems = []
const expect = (what, input, want) => {
  let got
  try { got = formatTables(input) } catch (e) { got = String(e) }
  if (got !== want) problems.push(`${what}: got\n${JSON.stringify(got)}\nexpected\n${JSON.stringify(want)}`)
  else if (formatTables(got) !== got) problems.push(`${what}: formatting it again changes it`)
}
const t = (...lines) => lines.join("\n")
expect("a plain table", t("a|b", "-|-", "1|two", "longer|x"), t("| a      | b   |", "| ------ | --- |", "| 1      | two |", "| longer | x   |"))
expect("alignment", t("|l|r|c|", "|:-|-:|:-:|", "|a|b|c|", "|aaaa|bbbb|cccc|", "|x|y|zz z|"), t("| l    |    r |  c   |", "| :--- | ---: | :--: |", "| a    |    b |  c   |", "| aaaa | bbbb | cccc |", "| x    |    y | zz z |"))
expect("text around it stays", t("# T  ", "", "a | b", "--- | ---", "1 | 2", "", "end | x  ", ""), t("# T  ", "", "| a   | b   |", "| --- | --- |", "| 1   | 2   |", "", "end | x  ", ""))
expect("too few and too many cells", t("|a|b|", "|-|-|", "|1|", "|1|2|3|"), t("| a   | b   |", "| --- | --- |", "| 1   |     |", "| 1   | 2   |"))
expect("escaped pipes", t("|a|b|", "|-|-|", "|x \\| y|`p\\|q`|"), t("| a      | b      |", "| ------ | ------ |", "| x \\| y | `p\\|q` |"))
expect("an escaped pipe at the end", t("|a|b|", "|-|-|", "|1|2 \\|"), t("| a   | b    |", "| --- | ---- |", "| 1   | 2 \\| |"))
expect("empty cells", t("|a||", "|-|-|", "||2|"), t("| a   |     |", "| --- | --- |", "|     | 2   |"))
expect("one column", t("|a|", "|-|", "|1|"), t("| a   |", "| --- |", "| 1   |"))
expect("no body", t("a|b", "-|-"), t("| a   | b   |", "| --- | --- |"))
expect("wrong number of cells is no table", t("a|b|c", "-|-", "1|2"), t("a|b|c", "-|-", "1|2"))
expect("not dashes is no table", t("a|b", "-|x", "1|2"), t("a|b", "-|x", "1|2"))
expect("a heading is no table", t("title", "---", "a|b"), t("title", "---", "a|b"))
expect("a line without a pipe ends it", t("a|b", "-|-", "1|2", "text", "3|4"), t("| a   | b   |", "| --- | --- |", "| 1   | 2   |", "text", "3|4"))
expect("code is left alone", t("```md", "a|b", "-|-", "~~~", "``", "a|b", "-|-", "````", "a|b", "-|-"), t("```md", "a|b", "-|-", "~~~", "``", "a|b", "-|-", "````", "| a   | b   |", "| --- | --- |"))
expect("unclosed code", t("~~~", "a|b", "-|-", "~~~ x", "a|b", "-|-"), t("~~~", "a|b", "-|-", "~~~ x", "a|b", "-|-"))
expect("indentation", t("  a|b", "-|-", " 1|2"), t("  | a   | b   |", "  | --- | --- |", "  | 1   | 2   |"))
expect("indented code", t("    a|b", "    -|-", "    1|2"), t("    a|b", "    -|-", "    1|2"))
expect("windows line endings", "a|b\r\n-|-\r\n1|2\r\n\r\nx", "| a   | b   |\r\n| --- | --- |\r\n| 1   | 2   |\r\n\r\nx")
expect("wide characters", t("|名前|b|", "|-|-|", "|日本語|1|", "|한글|2|", "|abc|3|"), t("| 名前   | b   |", "| ------ | --- |", "| 日本語 | 1   |", "| 한글   | 2   |", "| abc    | 3   |"))
expect("emoji", t("|a|b|", "|-|-:|", "|👍🏽 ok|1|", "|👨‍👩‍👧|2|", "|❤️ x|3|"), t("| a     |   b |", "| ----- | --: |", "| 👍🏽 ok |   1 |", "| 👨‍👩‍👧    |   2 |", "| ❤️ x  |   3 |"))
expect("combining marks", t("|a|b|", "|-|-|", "|cafe\u0301s|1|", "|cafes|1|"), t("| a     | b   |", "| ----- | --- |", "| cafe\u0301s | 1   |", "| cafes | 1   |"))
expect("two tables", t("a|b", "-|-", "1|2", "", "c|d", ":-:|-", "wide cell|2"), t("| a   | b   |", "| --- | --- |", "| 1   | 2   |", "", "|     c     | d   |", "| :-------: | --- |", "| wide cell | 2   |"))
expect("nothing", "", "")
if (problems.length) { console.error(problems.slice(0, 8).join("\n")); process.exit(1) }
console.log("ok")
