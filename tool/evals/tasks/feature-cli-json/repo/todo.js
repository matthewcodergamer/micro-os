import { readFileSync } from "node:fs"
const todos = JSON.parse(readFileSync(new URL("./todos.json", import.meta.url), "utf8"))
const [command] = process.argv.slice(2)
if (command === "list") {
  for (const t of todos) console.log(`${t.done ? "[x]" : "[ ]"} ${t.id}. ${t.title}`)
} else {
  console.log("usage: node todo.js list")
  process.exitCode = 1
}
