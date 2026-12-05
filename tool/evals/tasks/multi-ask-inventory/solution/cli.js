import { stock } from "./lib/stock.js"
import { orderTotal } from "./lib/totals.js"

const args = process.argv.slice(2)
const [command] = args
if (command === "report") {
  const at = args.indexOf("--low-stock")
  const limit = at >= 0 ? Number(args[at + 1]) : null
  for (const item of stock) {
    if (limit !== null && !(item.stock < limit)) continue
    console.log(`${item.sku} ${item.name}: ${item.stock}`)
  }
} else if (command === "total") {
  console.log(orderTotal([{ price: 4.5, qty: 2 }, { price: 19.99, qty: 1 }]))
} else {
  console.log("usage: node cli.js report|total")
  process.exitCode = 1
}
