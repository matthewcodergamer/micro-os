// The bookkeeper's file: one row per order of [month] ("2026-12").
export function exportMonth(orders, month) {
  const rows = orders
    .filter((o) => o.at.startsWith(month))
    .map((o) => [o.at.slice(0, 10), o.customer, o.lines.length, o.total.toFixed(2)].join(","))
  return ["date,customer,lines,total", ...rows].join("\n") + "\n"
}
