// Can we send mail to this?
export function isEmail(text) {
  return typeof text === "string" && text.trim().includes("@")
}
