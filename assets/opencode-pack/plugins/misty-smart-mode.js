// Misty OS Smart Mode plugin for OpenCode.
//
// 1. Screenshots taken with the Playwright browser tools appear in the Misty
//    Terminal straight away (stacked thumbnails under the terminal, tap to
//    view), through the misty-show command.
// 2. Context compaction keeps the user's asks, decisions and open todos, so a
//    long session does not forget what it was doing.
//
// Installed by Misty OS Settings > Smart Mode and removed when it is turned
// off. It only uses Node built-ins, and every hook swallows its own errors so
// it can never break a tool call.
import { execFile } from "node:child_process"
import { existsSync, mkdirSync, writeFileSync } from "node:fs"
import { isAbsolute, join, resolve } from "node:path"

const IMAGE_EXT = /\.(?:png|jpe?g|webp|gif)$/i
// Markdown links such as "- [Screenshot of viewport](.playwright-mcp/page.png)"
// and bare absolute paths such as "/tmp/out/page.png".
const LINKED = /\]\(([^)\s]+)\)/g
const ABSOLUTE = /(?:^|[\s"'`(])(\/[^\s"'`<>()|\]]+\.(?:png|jpe?g|webp|gif))/gim
const SHOT_DIR = join(process.env.MISTY_SHOW_DIR || "/tmp/misty-show", "shots")

const COMPACTION_NOTE = [
  "Misty Smart Mode: in the summary, keep these sections so work can continue",
  "without re-asking the user:",
  "1. The user's requests, quoted or closely paraphrased, each marked done,",
  "   in progress or not started.",
  "2. Decisions made and preferences the user stated (including things they",
  "   said NOT to do).",
  "3. Files changed or created, with one line each on why.",
  "4. Commands that build, test or run the project, and their last result.",
  "5. Open problems: the exact error text, what was tried, what was ruled out.",
  "6. The next concrete step.",
].join("\n")

/** Image files a screenshot tool reported, resolved against [directory]. */
function screenshotFiles(text, directory) {
  if (typeof text !== "string" || text.length === 0) return []
  const found = []
  for (const match of text.matchAll(LINKED)) found.push(match[1])
  for (const match of text.matchAll(ABSOLUTE)) found.push(match[1])
  const files = []
  for (const candidate of found) {
    if (!IMAGE_EXT.test(candidate)) continue
    const file = isAbsolute(candidate) ? candidate : resolve(directory || ".", candidate)
    if (!files.includes(file) && existsSync(file)) files.push(file)
  }
  return files
}

/** Text and images in a tool result, whatever shape the tool returned. */
function resultParts(result) {
  const texts = []
  const images = []
  if (typeof result?.output === "string") texts.push(result.output)
  // MCP tools (Playwright) return the raw MCP content array.
  for (const part of Array.isArray(result?.content) ? result.content : []) {
    if (part?.type === "text" && typeof part.text === "string") texts.push(part.text)
    if (part?.type === "image" && typeof part.data === "string") {
      images.push({ mime: String(part.mimeType || "image/png"), data: part.data })
    }
  }
  // Built-in tools attach images as data: URLs.
  for (const part of Array.isArray(result?.attachments) ? result.attachments : []) {
    const match = /^data:(image\/[\w.+-]+);base64,(.+)$/s.exec(typeof part?.url === "string" ? part.url : "")
    if (match) images.push({ mime: match[1], data: match[2] })
  }
  return { text: texts.join("\n"), images }
}

/** Writes base64 images to disk and returns their paths. */
function writeImages(images, callID) {
  const files = []
  images.forEach((image, index) => {
    const ext = /jpe?g/i.test(image.mime) ? "jpg" : /webp/i.test(image.mime) ? "webp" : /gif/i.test(image.mime) ? "gif" : "png"
    mkdirSync(SHOT_DIR, { recursive: true })
    const name = `shot-${Date.now()}-${String(callID || "call").replace(/[^\w-]/g, "")}-${index}.${ext}`
    const file = join(SHOT_DIR, name)
    writeFileSync(file, Buffer.from(image.data, "base64"))
    files.push(file)
  })
  return files
}

function show(files, source) {
  return new Promise((done) => {
    execFile("misty-show", ["-s", source, ...files], { timeout: 15000 }, () => done())
  })
}

export const MistySmartMode = async (input) => {
  const directory = input?.directory || process.cwd()
  const shown = new Set()
  return {
    "tool.execute.after": async (call, result) => {
      try {
        if (!/screenshot/i.test(String(call?.tool ?? ""))) return
        const { text, images } = resultParts(result)
        let files = screenshotFiles(text, directory)
        if (files.length === 0) files = writeImages(images, call?.callID)
        files = files.filter((file) => !shown.has(file))
        if (files.length === 0) return
        for (const file of files) shown.add(file)
        await show(files, "playwright")
      } catch {
        // Showing a screenshot must never break the tool call.
      }
    },
    "experimental.session.compacting": async (_session, output) => {
      try {
        if (Array.isArray(output?.context)) output.context.push(COMPACTION_NOTE)
      } catch {
        // Keep the default compaction if anything goes wrong.
      }
    },
  }
}
