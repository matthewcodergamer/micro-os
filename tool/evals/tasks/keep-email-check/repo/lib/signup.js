import { isEmail } from "./email.js"

export function signup(form) {
  if (!isEmail(form.email)) return { ok: false, error: "Enter your email address" }
  return { ok: true, email: form.email.trim().toLowerCase() }
}
