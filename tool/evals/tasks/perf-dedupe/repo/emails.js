export function uniqueEmails(list) {
  const out = []
  for (const email of list) {
    const key = email.trim().toLowerCase()
    if (!out.some((e) => e.trim().toLowerCase() === key)) out.push(email)
  }
  return out
}
