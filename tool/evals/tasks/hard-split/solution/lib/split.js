const DECIMALS = { JPY: 0, KRW: 0, VND: 0, CLP: 0, BHD: 3, KWD: 3, OMR: 3, JOD: 3, TND: 3 }

/** "12.50" as 1250n with 2 decimals. */
function read(value, what) {
  let text = typeof value === "number" && Number.isFinite(value) ? String(value) : value
  if (typeof value === "number" && /e/i.test(String(text))) text = plain(value)
  const m = typeof text === "string" ? /^(-?)(\d+)(?:\.(\d+))?$/.exec(text) : null
  if (!m) throw new RangeError(`${what} is not a decimal number: ${value}`)
  const digits = BigInt(m[2] + (m[3] ?? ""))
  return { units: m[1] ? -digits : digits, decimals: (m[3] ?? "").length }
}

/** 1e-7 as "0.0000001". */
function plain(number) {
  const [head, exponent] = String(number).split("e")
  const [whole, part = ""] = head.replace("-", "").split(".")
  const move = Number(exponent)
  const digits = whole + part
  const point = whole.length + move
  const text = point <= 0 ? "0." + "0".repeat(-point) + digits : digits.padEnd(point, "0").slice(0, point) + (digits.length > point ? "." + digits.slice(point) : "")
  return (number < 0 ? "-" : "") + text
}

export function split(amount, weights, currency) {
  const decimals = Object.hasOwn(DECIMALS, currency) ? DECIMALS[currency] : 2
  if (typeof amount !== "string") throw new RangeError("amount must be a decimal string")
  const money = read(amount, "amount")
  if (money.decimals > decimals) throw new RangeError(`${currency} has ${decimals} decimals: ${amount}`)
  const total = (money.units < 0n ? -money.units : money.units) * 10n ** BigInt(decimals - money.decimals)
  if (!Array.isArray(weights) || !weights.length) throw new RangeError("no weights")
  const read_ = weights.map((w) => read(w, "weight"))
  const most = Math.max(...read_.map((w) => w.decimals))
  const parts = read_.map((w) => w.units * 10n ** BigInt(most - w.decimals))
  if (parts.some((p) => p < 0n)) throw new RangeError("a weight is negative")
  const sum = parts.reduce((a, b) => a + b, 0n)
  if (!sum) throw new RangeError("all weights are zero")
  const shares = parts.map((p) => (total * p) / sum)
  const lost = parts.map((p, i) => ({ i, rest: (total * p) % sum }))
  lost.sort((a, b) => (a.rest === b.rest ? a.i - b.i : a.rest > b.rest ? -1 : 1))
  let left = total - shares.reduce((a, b) => a + b, 0n)
  for (const { i } of lost) {
    if (!left) break
    shares[i]++
    left--
  }
  return shares.map((units) => {
    const text = String(units).padStart(decimals + 1, "0")
    const shown = decimals ? `${text.slice(0, -decimals)}.${text.slice(-decimals)}` : text
    return money.units < 0n && units ? "-" + shown : shown
  })
}
