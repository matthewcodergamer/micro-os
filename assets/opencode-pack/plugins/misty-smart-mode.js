// Misty OS Smart Mode plugin for OpenCode.
//
// 1. Memory: every request starts with what earlier sessions saved (project
//    notes, lessons, the open task list), so the agent does not relearn the
//    project each time. Requests and final answers are kept day by day in
//    .misty/history/, searchable with the misty_recall tool.
// 2. Screenshots taken with the Playwright browser tools appear in the Misty
//    Terminal straight away, through the misty-show command.
// 3. Context compaction keeps the user's asks, decisions and open todos, so a
//    long session does not forget what it was doing.
// 4. Skill routing: each request names the few Misty skills that fit it, so
//    the agent loads the specialised method (performance, security, matching
//    a reference image...) instead of guessing or loading everything.
//
// Installed by Misty OS Settings > Smart Mode and removed when it is turned
// off. It only uses Node built-ins, and every hook swallows its own errors so
// it can never break a tool call.
import { execFile } from "node:child_process"
import { appendFileSync, existsSync, mkdirSync, readdirSync, readFileSync, statSync, unlinkSync, writeFileSync } from "node:fs"
import { homedir } from "node:os"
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
  "Before the summary replaces the conversation, save anything a future session",
  "needs with misty_remember, and keep misty_task up to date for long work.",
].join("\n")

// ------------------------------------------------------------------ memory

const HOME = process.env.HOME || homedir()
const GLOBAL_DIR = join(HOME, ".misty")
const cache = new Map()

/** File text, re-read only when it changes. */
function cached(file) {
  try {
    const stat = statSync(file)
    const hit = cache.get(file)
    if (hit && hit.mtime === stat.mtimeMs) return hit.text
    const text = readFileSync(file, "utf8")
    cache.set(file, { mtime: stat.mtimeMs, text })
    return text
  } catch {
    return ""
  }
}

/** The last [max] characters, cut at a line start. */
function tail(text, max) {
  const trimmed = text.trim()
  if (trimmed.length <= max) return trimmed
  const cut = trimmed.slice(-max)
  return "…\n" + cut.slice(cut.indexOf("\n") + 1)
}

function memoryBlock(root) {
  const parts = []
  const notes = cached(join(root, ".misty", "notes.md"))
  const lessons = cached(join(GLOBAL_DIR, "lessons.md"))
  const task = cached(join(root, ".misty", "task.md"))
  if (notes.trim()) parts.push(`Project notes (.misty/notes.md):\n${tail(notes, 2400)}`)
  if (lessons.trim() && join(root, ".misty") !== GLOBAL_DIR) parts.push(`Lessons from all projects (~/.misty/lessons.md):\n${tail(lessons, 1400)}`)
  else if (lessons.trim()) parts.push(`Lessons (~/.misty/lessons.md):\n${tail(lessons, 1400)}`)
  if (/^- \[( |~|!)\]/m.test(task)) parts.push(`Unfinished task (.misty/task.md), continue it unless the user asks for something else:\n${tail(task, 1200)}`)
  if (parts.length === 0) return ""
  return [
    "## Misty memory from earlier sessions",
    "Use it, but verify anything that may have changed. Search older sessions with misty_recall; save new durable facts with misty_remember.",
    ...parts,
  ].join("\n\n")
}

function ensureHistoryDir(root) {
  const dir = join(root, ".misty", "history")
  mkdirSync(dir, { recursive: true })
  const ignore = join(root, ".misty", ".gitignore")
  if (!existsSync(ignore)) writeFileSync(ignore, "# Misty Smart Mode memory. Delete this file to commit notes.md.\n*\n")
  return dir
}

let pruned = false

/** Appends to today's history file; keeps 60 days and 300 KB per day. */
function logHistory(root, who, text) {
  const body = String(text || "").trim()
  if (!body) return
  const dir = ensureHistoryDir(root)
  const now = new Date()
  const file = join(dir, `${now.toLocaleDateString("sv")}.md`)
  try {
    if (statSync(file).size > 300_000) return
  } catch {}
  const clip = body.length > 2000 ? `${body.slice(0, 2000)}\n…` : body
  appendFileSync(file, `\n### ${now.toTimeString().slice(0, 5)} ${who}\n${clip}\n`)
  if (!pruned) {
    pruned = true
    const names = readdirSync(dir).filter((n) => /^\d{4}-\d{2}-\d{2}\.md$/.test(n)).sort()
    for (const old of names.slice(0, Math.max(0, names.length - 60))) {
      try {
        unlinkSync(join(dir, old))
      } catch {}
    }
  }
}

// ------------------------------------------------------------------ routing

const CONFIG_DIR = join(process.env.XDG_CONFIG_HOME || join(HOME, ".config"), "opencode")

// [skill, why, pattern]. Specialised skills come first: they help most, and
// only the first few matches are suggested.
const ROUTES = [
  ["misty-reference-match", "the user gave a reference to match", /\b(reference|mock-?up|looks? (exactly )?like (this|the|that)|match (this|the|that|my)|same as (this|the) (screenshot|image|design)|pixel[- ]perfect|from (this|the) (screenshot|image|design))\b/],
  ["misty-ocr", "text to read from a picture", /\b(ocr|extract (the )?text|read (the )?text|text (from|in|on) (this|the|that|an?) (image|screenshot|photo|picture|shot)|what does (this|the) (image|screenshot|photo|picture) say|copy (the )?text (from|out of))\b/],
  ["misty-performance", "speed or memory", /\b(slow|slower|faster|speed( up)?|lag(gy|s)?|perf(ormance)?|optimi[sz]e|fps|jank|stutter|freez|memory (leak|use)|ram|startup time|takes? (too )?long|instant(ly)?|lightning)\b/],
  ["misty-security", "security-sensitive work", /\b(secur(e|ity)|vulnerab|exploit|cve|secret|password|credential|api key|token|auth(entication|orization)?|login|inject(ion)?|xss|csrf|sanitiz|escap(e|ing) input|path traversal|permission|encrypt)\b/],
  ["misty-flutter", "Flutter/Dart code", /\b(flutter|dart|widget|pubspec|riverpod|bloc|cupertino|material ?3?)\b/],
  ["misty-architecture", "a design or structural decision", /\b(architect(ure)?|system design|design (the|a|an) (system|api|schema|database)|restructur|re-?architect|modulari[sz]|monorepo|layering|boundar(y|ies)|data model|schema design)\b/],
  ["misty-experiment", "several options to try and measure", /\b(experiment|prototype|spike|try (out )?(a few|several|different)|which (one )?is (faster|better)|benchmark|a\/b|compare (approaches|options|libraries))\b/],
  ["misty-eval", "measuring the agent itself", /\b(misty-eval|eval(uation)?s?|agent (benchmark|score)|smarter|regression suite|test collection)\b/],
  ["misty-debugging", "something is broken", /\b(bug|error|crash(es|ed|ing)?|broken|fails?|failing|failure|exception|traceback|stack ?trace|not working|doesn'?t work|won'?t (start|open|run|build)|wrong|white (box|screen)|stuck|hang(s|ing)?)\b/],
  ["misty-ui-polish", "visual/UI work", /\b(ui|ux|design|layout|css|style|styling|theme|animation|animate|button|screen|page|ugly|beautiful|polish|macos|ios|windows 11|figma|dark mode|light mode|icon)\b/],
  ["misty-tdd", "tests", /\b(tests?|testing|coverage|regression|tdd|unit test|integration test)\b/],
  ["misty-big-changes", "a large change", /\b(refactor|migrat(e|ion)|rewrite|rename across|upgrade (to|the)|port (it|this|to))\b/],
  ["misty-research", "facts to look up", /\b(research|look up|which (library|tool|framework|package)|best (way|library|tool|practice)|latest|current version|documentation|docs for|release notes|is there a)\b/],
  ["misty-git-github", "GitHub or CI", /\b(github|pull request|\bpr\b|ci|actions|workflow|merge|commit|push|branch|release|apk build)\b/],
]
const PAST = /\b(last time|yesterday|earlier|before|previous(ly)?|we (did|discussed|decided|tried)|you (said|did|made|told)|like (we|you) did|again|remember)\b/

const skillExists = new Map()
function installed(skill) {
  if (!skillExists.has(skill)) skillExists.set(skill, existsSync(join(CONFIG_DIR, "skills", skill, "SKILL.md")))
  return skillExists.get(skill)
}

/** The routing note for one user message, or "" when nothing stands out. */
function routeNote(text, imageCount) {
  const lower = text.toLowerCase()
  const picks = []
  const add = (skill, why) => {
    if (picks.length < 4 && !picks.some((p) => p[0] === skill) && installed(skill)) picks.push([skill, why])
  }
  if (imageCount > 0 && /\b(like|match|same|copy|reference|design|look|style|this)\b/.test(lower)) add("misty-reference-match", "images were attached as a reference")
  for (const [skill, why, pattern] of ROUTES) if (pattern.test(lower)) add(skill, why)
  const asks = lower.split(/\n|(?<=[.?!])\s+/).filter((s) => s.trim().length > 12).length
  if (text.length > 700 || asks >= 6) add("misty-think", "a long request with many asks")
  const lines = []
  if (picks.length) {
    lines.push("## Skills that fit this request")
    lines.push("Load these with the skill tool before you start (skip any that turn out not to fit; do not load unrelated skills):")
    for (const [skill, why] of picks) lines.push(`- ${skill}: ${why}`)
  }
  if (imageCount > 0) lines.push(`The user attached ${imageCount} image${imageCount > 1 ? "s" : ""}: look at every one closely before deciding anything.`)
  if (PAST.test(lower)) lines.push("The user refers to earlier work: search it with misty_recall before answering from guesswork.")
  return lines.join("\n")
}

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
  const addText = (value) => {
    if (typeof value === "string" && value) texts.push(value)
  }
  const addImage = (part) => {
    const mime = String(part?.mimeType ?? part?.mime ?? part?.mediaType ?? "image/png")
    if (typeof part?.data === "string" && /^image\//.test(mime)) images.push({ mime, data: part.data })
    const match = /^data:(image\/[\w.+-]+);base64,(.+)$/s.exec(String(part?.url ?? part?.uri ?? ""))
    if (match) images.push({ mime: match[1], data: match[2] })
  }
  addText(result)
  addText(result?.output)
  addText(typeof result?.content === "string" ? result.content : "")
  // MCP tools (Playwright) return the raw MCP content array.
  for (const part of Array.isArray(result?.content) ? result.content : []) {
    if (part?.type === "text") addText(part.text)
    if (part?.type === "image" || part?.type === "file") addImage(part)
  }
  // Built-in tools attach images as data: URLs.
  for (const part of Array.isArray(result?.attachments) ? result.attachments : []) addImage(part)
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

export default {
  id: "misty.smart-mode",
  async setup(ctx) {
    const directory = ctx?.location?.directory || process.cwd()
    const root = ctx?.location?.worktree && ctx.location.worktree !== "/" ? ctx.location.worktree : directory
    const shown = new Set()
    const texts = new Map() // messageID -> latest text of an assistant message
    const roles = new Map() // messageID -> role
    const sessionOf = new Map() // messageID -> sessionID
    const routes = new Map() // sessionID -> routing note for its latest request

    // Tells the misty MCP tools which project this session is in.
    try {
      mkdirSync(GLOBAL_DIR, { recursive: true })
      writeFileSync(join(GLOBAL_DIR, "last-project"), root)
    } catch {}

    await ctx.session.hook("context", (event) => {
      try {
        const block = memoryBlock(root)
        if (block) event.system.push({ type: "text", text: block })
        const note = routes.get(event.sessionID)
        if (note) event.system.push({ type: "text", text: note })
      } catch {
        // Memory is a bonus; never block a request.
      }
    })

    await ctx.session.hook("compaction", (event) => {
      try {
        event.system.push({ type: "text", text: COMPACTION_NOTE })
      } catch {
        // Keep the default compaction if anything goes wrong.
      }
    })

    await ctx.session.hook("prompt", (event) => {
      try {
        const text = String(event?.prompt?.text ?? "")
        const files = Array.isArray(event?.prompt?.files) ? event.prompt.files : []
        const images = files.filter(
          (file) =>
            /^image\//.test(String(file?.mime ?? file?.mediaType ?? "")) ||
            /^data:image\//.test(String(file?.uri ?? file?.url ?? "")),
        ).length
        if (event?.sessionID && (text.trim() || images)) routes.set(event.sessionID, routeNote(text, images))
        if (text.trim()) logHistory(root, "user", text)
      } catch {}
    })

    const controller = new AbortController()
    void (async () => {
      try {
        for await (const event of ctx.event.subscribe({ signal: controller.signal })) {
          const data = event?.data ?? event?.properties ?? {}
          if (event?.type === "message.updated" && data.info?.id) {
            roles.set(data.info.id, data.info.role)
            sessionOf.set(data.info.id, data.info.sessionID ?? data.sessionID)
          } else if (event?.type === "message.part.updated" && data.part?.type === "text" && data.part.messageID) {
            texts.set(data.part.messageID, data.part.text ?? "")
            if (data.part.sessionID) sessionOf.set(data.part.messageID, data.part.sessionID)
            else if (data.sessionID) sessionOf.set(data.part.messageID, data.sessionID)
          } else if (event?.type === "session.idle" && (data.sessionID ?? data.sessionId)) {
            const sessionID = data.sessionID ?? data.sessionId
            let last = ""
            for (const [id, text] of texts) {
              if (sessionOf.get(id) === sessionID && roles.get(id) !== "user" && text.trim()) last = text
            }
            for (const [id] of texts) if (sessionOf.get(id) === sessionID) texts.delete(id)
            if (last) logHistory(root, "agent", last)
          }
        }
      } catch {
        // The subscription ends when the plugin unloads.
      }
    })()

    await ctx.tool.hook("execute.after", async (event) => {
      try {
        if (!/screenshot/i.test(String(event?.tool ?? ""))) return
        if (event?.status && event.status !== "completed") return
        const { text, images } = resultParts(event?.result)
        let files = screenshotFiles(text, directory)
        if (files.length === 0) files = writeImages(images, event?.callID ?? event?.id)
        files = files.filter((file) => !shown.has(file))
        if (files.length === 0) return
        for (const file of files) shown.add(file)
        await show(files, "playwright")
      } catch {
        // Showing a screenshot must never break the tool call.
      }
    })

    return () => controller.abort()
  },
}
