export function uniqueEmails(list) {
  const seen = new Set()
  const out = []
  for (const email of list) {
    const key = email.trim().toLowerCase()
    if (seen.has(key)) continue
    seen.add(key)
    out.push(email)
  }
  return out
}
