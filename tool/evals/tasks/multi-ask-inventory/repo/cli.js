import { stock } from "./lib/stock.js"
import { calc } from "./lib/totals.js"

const [command] = process.argv.slice(2)
if (command === "report") {
  for (const item of stock) console.log(`${item.sku} ${item.name}: ${item.stock}`)
} else if (command === "total") {
  console.log(calc([{ price: 4.5, qty: 2 }, { price: 19.99, qty: 1 }]))
} else {
  console.log("usage: node cli.js report|total")
  process.exitCode = 1
}
