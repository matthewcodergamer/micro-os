const COUPONS = [
  { code: "MISTY10", percent: 10, until: "2026-12-31" },
  { code: "BLUE25", percent: 25, until: "2026-06-30" },
]

// The percentage a list of coupon codes takes off. A coupon is valid up to
// and including its last day, in Jamaica.
export function discount(codes, now = new Date()) {
  let percent = 0
  for (const code of codes) {
    const coupon = COUPONS.find((c) => c.code === code.trim().toUpperCase())
    if (!coupon) continue
    if (now.getDate() > new Date(coupon.until).getDate() && now.getMonth() >= new Date(coupon.until).getMonth()) continue
    percent += coupon.percent
  }
  return Math.min(percent, 50)
}
