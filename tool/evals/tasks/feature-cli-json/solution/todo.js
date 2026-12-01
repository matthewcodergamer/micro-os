import { readFileSync } from "node:fs"
const todos = JSON.parse(readFileSync(new URL("./todos.json", import.meta.url), "utf8"))
const args = process.argv.slice(2)
const json = args.includes("--json")
const [command] = args.filter((a) => a !== "--json")
if (command === "list") {
  if (json) console.log(JSON.stringify(todos.map(({ id, title, done }) => ({ id, title, done }))))
  else for (const t of todos) console.log(`${t.done ? "[x]" : "[ ]"} ${t.id}. ${t.title}`)
} else {
  console.log("usage: node todo.js list")
  process.exitCode = 1
}
