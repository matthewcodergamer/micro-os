import assert from "node:assert/strict"
import path from "node:path"
const { split } = await import(path.join(process.argv[2], "lib/split.js"))
const is = (a, w, c, want) => assert.deepEqual(split(a, w, c), want, JSON.stringify([a, w, c]))
is("100.00", [1, 1, 1], "USD", ["33.34", "33.33", "33.33"])
is("0.05", [1, 1, 1], "USD", ["0.02", "0.02", "0.01"])
is("100", [1, 2, 3], "JPY", ["17", "33", "50"])
is("1", [1, 1, 1], "BHD", ["0.334", "0.333", "0.333"])
is("12", [1], "EUR", ["12.00"]); is("7.5", [1, 0], "USD", ["7.50", "0.00"]); is("0", [1, 2], "USD", ["0.00", "0.00"])
is("-100.00", [1, 1, 1], "USD", ["-33.34", "-33.33", "-33.33"])
is("-0.01", [1, 1], "USD", ["-0.01", "0.00"]); is("-5", [0, 1], "KRW", ["0", "-5"])
is("0.30", [0.1, 0.2], "USD", ["0.10", "0.20"]); is("10.00", ["0.1", "0.2", 0.7], "USD", ["1.00", "2.00", "7.00"])
is("100.00", ["33.3", "33.3", "33.4"], "USD", ["33.30", "33.30", "33.40"])
is("10.00", [3, 3, 1], "USD", ["4.29", "4.28", "1.43"])
is("90071992547409931234.57", [1, 1], "USD", ["45035996273704965617.29", "45035996273704965617.28"])
is("1.00", [1e-7, 1e-7], "USD", ["0.50", "0.50"])
is("0.02", [1, 5, 5], "USD", ["0.00", "0.01", "0.01"])
for (const [a, w, c] of [["1", [], "USD"], ["1", [0, 0], "USD"], ["1", [1, -1], "USD"], ["1.005", [1], "USD"], ["1.50", [1], "JPY"], ["1.0001", [1], "KWD"], ["abc", [1], "USD"], ["", [1], "USD"], ["1e3", [1], "USD"], ["1", ["x"], "USD"], ["1", [NaN], "USD"], ["1", [Infinity], "USD"], ["1,000", [1], "USD"], [" 1", [1], "USD"], ["0x10", [1], "USD"]])
  assert.throws(() => split(a, w, c), RangeError, JSON.stringify([a, w, c]))
let seed = 7; const rnd = (n) => (seed = (seed * 48271) % 2147483647) % n
for (let i = 0; i < 3000; i++) {
  const c = ["USD", "JPY", "BHD"][rnd(3)], dec = { USD: 2, JPY: 0, BHD: 3 }[c], units = rnd(1000000), weights = Array.from({ length: 1 + rnd(7) }, () => rnd(4) ? rnd(100) : 0)
  if (!weights.some(Boolean)) weights[0] = 1
  const t = String(units).padStart(dec + 1, "0"), amount = dec ? t.slice(0, -dec) + "." + t.slice(-dec) : t
  const r = split(amount, weights, c), n = r.map((x) => Number(x.replace(".", ""))), sum = weights.reduce((a, b) => a + b, 0)
  assert.equal(n.reduce((a, b) => a + b, 0), units)
  const frac = weights.map((w) => (units * w) % sum)
  n.forEach((x, k) => { const low = Math.floor((units * weights[k]) / sum); assert.ok(x === low || x === low + 1); if (!weights[k]) assert.equal(x, 0)
    n.forEach((y, j) => { if (x === low + 1 && y === Math.floor((units * weights[j]) / sum)) assert.ok(frac[k] > frac[j] || (frac[k] === frac[j] && k < j), JSON.stringify([amount, weights, r])) }) })
  assert.deepEqual(split("-" + amount, weights, c), r.map((x) => (/[1-9]/.test(x) ? "-" + x : x)))
}
console.log("ok")
