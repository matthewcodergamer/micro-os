const UNITS = { s: 1, m: 60, h: 3600, d: 86400 }

export function parseDuration(text) {
  const input = String(text).trim().toLowerCase()
  if (/^\d+(\.\d+)?$/.test(input)) return Number(input)
  const re = /(\d+(?:\.\d+)?)\s*([smhd])\s*/gy
  let total = 0, matched = 0, m
  while ((m = re.exec(input))) { total += Number(m[1]) * UNITS[m[2]]; matched = re.lastIndex }
  if (!input || matched !== input.length) throw new Error(`bad duration: ${text}`)
  return total
}
