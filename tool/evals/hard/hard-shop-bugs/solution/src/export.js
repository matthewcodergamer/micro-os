import { jamaicaDay } from "./days.js"

const cell = (value) => (/[",\r\n]/.test(value) ? `"${String(value).replace(/"/g, '""')}"` : String(value))

// The bookkeeper's file: one row per order of [month] ("2026-12").
export function exportMonth(orders, month) {
  const rows = orders
    .filter((o) => jamaicaDay(o.at).startsWith(month))
    .map((o) => [jamaicaDay(o.at), o.customer, o.lines.length, o.total.toFixed(2)].map(cell).join(","))
  return ["date,customer,lines,total", ...rows].join("\n") + "\n"
}
