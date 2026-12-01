#!/usr/bin/env node
// misty-mind: thinking, memory and project-map tools for OpenCode (MCP over
// stdio). Installed by Misty OS Smart Mode; Node built-ins only, so it starts
// instantly and works offline.
//
// Tools (OpenCode names them misty_<tool>):
//   think     step-by-step reasoning with revisions and branches
//   recall    search what earlier sessions learned: project notes, lessons,
//             session history and the task list
//   remember  save a durable fact, decision, lesson, bug cause or command
//   task      keep a long task's plan and progress on disk, so it survives
//             context compaction and new sessions
//   map       index the repository (files, languages, symbols) and find where
//             things are defined without reading every file
//
// Memory lives in plain Markdown so the user can read and edit it:
//   <project>/.misty/notes.md       facts, decisions, commands, bug causes
//   <project>/.misty/task.md        the current long task
//   <project>/.misty/history/*.md   one file per day of sessions (written by
//                                    the Smart Mode plugin)
//   ~/.misty/lessons.md             lessons that apply to every project
import { createInterface } from "node:readline"
import { existsSync, mkdirSync, readdirSync, readFileSync, statSync, writeFileSync } from "node:fs"
import { homedir } from "node:os"
import { dirname, extname, join, relative, resolve } from "node:path"

const HOME = process.env.HOME || homedir()
const GLOBAL_DIR = join(HOME, ".misty")

// --------------------------------------------------------------- paths

/** The nearest folder at or above [dir] with .git or .misty, or null. */
function markedRoot(dir) {
  for (let up = resolve(dir); ; up = dirname(up)) {
    if (up !== HOME && (existsSync(join(up, ".git")) || existsSync(join(up, ".misty")))) return up
    if (dirname(up) === up) return null
  }
}

/**
 * The project root: an explicit directory, else the git root around the
 * server's working directory, else the project the Smart Mode plugin saw
 * last (it writes ~/.misty/last-project on every request).
 */
function projectRoot(directory) {
  if (directory) return markedRoot(directory) ?? resolve(directory)
  const fromCwd = markedRoot(process.env.MISTY_PROJECT || process.cwd())
  if (fromCwd) return fromCwd
  try {
    const file = join(GLOBAL_DIR, "last-project")
    if (Date.now() - statSync(file).mtimeMs < 12 * 3_600_000) {
      const last = readFileSync(file, "utf8").trim()
      if (last && existsSync(last)) return last
    }
  } catch {}
  return resolve(process.cwd())
}

const mistyDir = (root) => join(root, ".misty")

function ensureDir(dir) {
  mkdirSync(dir, { recursive: true })
  // Memory stays out of the user's commits unless they choose otherwise.
  if (dir.endsWith("/.misty") && !existsSync(join(dir, ".gitignore"))) {
    try {
      writeFileSync(join(dir, ".gitignore"), "# Misty Smart Mode memory. Delete this file to commit notes.md.\n*\n")
    } catch {}
  }
  return dir
}

function readText(file, max = 400_000) {
  try {
    const stat = statSync(file)
    if (!stat.isFile()) return ""
    const text = readFileSync(file, "utf8")
    return text.length > max ? text.slice(-max) : text
  } catch {
    return ""
  }
}

// Local date, so notes match the user's calendar.
const today = () => new Date().toLocaleDateString("sv")
const clock = () => new Date().toTimeString().slice(0, 5)

// --------------------------------------------------------------- think

const thoughts = []
const branches = new Map()

function think(args) {
  const thought = typeof args?.thought === "string" ? args.thought.trim() : ""
  const thoughtNumber = Number.isInteger(args?.thoughtNumber) ? args.thoughtNumber : 0
  let totalThoughts = Number.isInteger(args?.totalThoughts) ? args.totalThoughts : 0
  if (!thought || thoughtNumber < 1 || totalThoughts < 1 || typeof args?.nextThoughtNeeded !== "boolean") {
    throw new Error("thought (text), thoughtNumber (>= 1), totalThoughts (>= 1) and nextThoughtNeeded (boolean) are required")
  }
  if (thoughtNumber > totalThoughts) totalThoughts = thoughtNumber
  const entry = { ...args, thought, thoughtNumber, totalThoughts }
  thoughts.push(entry)
  if (thoughts.length > 500) thoughts.shift()
  if (entry.branchId && entry.branchFromThought) {
    const list = branches.get(entry.branchId) ?? []
    list.push(entry)
    branches.set(entry.branchId, list)
  }
  const reply = {
    thoughtNumber,
    totalThoughts,
    nextThoughtNeeded: args.nextThoughtNeeded,
    branches: [...branches.keys()],
    thoughtHistoryLength: thoughts.length,
  }
  if (!args.nextThoughtNeeded) {
    reply.reminder =
      "Before acting: does the conclusion meet every requirement, and did you check it against real evidence (code, output, docs)? If you learned something durable, misty_remember it."
  }
  return JSON.stringify(reply, null, 2)
}

// --------------------------------------------------------------- recall

const STOP = new Set(
  "a an and are as at be but by can do for from has have how i if in into is it its of on or so that the this to was we what when where which who why will with you your".split(" "),
)

function tokens(text) {
  return String(text)
    .toLowerCase()
    .split(/[^a-z0-9_.\-/]+/)
    .flatMap((word) => (word.includes(".") || word.includes("/") ? [word, ...word.split(/[./]/)] : [word]))
    .filter((word) => word.length > 1 && !STOP.has(word))
}

/** Splits Markdown into sections (headings or blank-line paragraphs). */
function chunks(text, file, kind, mtime) {
  const lines = text.split("\n")
  const out = []
  let start = 0
  let buffer = []
  let heading = ""
  const flush = (end) => {
    const body = buffer.join("\n").trim()
    if (body) out.push({ file, kind, mtime, line: start + 1, end, heading, text: body.slice(0, 1600) })
    buffer = []
  }
  lines.forEach((line, index) => {
    const isHeading = /^#{1,6}\s/.test(line)
    if (isHeading || (line.trim() === "" && buffer.join("\n").length > 500)) {
      flush(index)
      start = index
      if (isHeading) heading = line.replace(/^#+\s*/, "")
    }
    if (line.trim() !== "" || buffer.length) buffer.push(line)
  })
  flush(lines.length)
  return out
}

function memoryFiles(root, scope) {
  const files = []
  const add = (file, kind) => {
    try {
      const stat = statSync(file)
      if (stat.isFile()) files.push({ file, kind, mtime: stat.mtimeMs })
    } catch {}
  }
  const addHistory = (dir, kind) => {
    try {
      for (const name of readdirSync(dir).filter((n) => n.endsWith(".md")).sort().slice(-60)) {
        add(join(dir, name), kind)
      }
    } catch {}
  }
  if (scope !== "global") {
    const dir = mistyDir(root)
    add(join(dir, "notes.md"), "note")
    add(join(dir, "task.md"), "task")
    addHistory(join(dir, "history"), "history")
  }
  if (scope !== "project") {
    add(join(GLOBAL_DIR, "lessons.md"), "lesson")
    add(join(GLOBAL_DIR, "notes.md"), "note")
    addHistory(join(GLOBAL_DIR, "history"), "history")
  }
  return files
}

function recall(args) {
  const query = String(args?.query ?? "").trim()
  if (!query) throw new Error("query is required: a few words about what you need to remember")
  const root = projectRoot(args?.directory)
  const scope = ["project", "global"].includes(args?.scope) ? args.scope : "all"
  const limit = Math.min(Math.max(Number.isInteger(args?.limit) ? args.limit : 8, 1), 25)
  const terms = [...new Set(tokens(query))]
  const all = []
  for (const { file, kind, mtime } of memoryFiles(root, scope)) {
    all.push(...chunks(readText(file), file, kind, mtime))
  }
  if (all.length === 0) {
    return `No memory saved yet for ${root} (looked in .misty/ and ~/.misty/). Use misty_remember to save durable facts as you learn them.`
  }
  // BM25-style scoring over sections, with a small boost for notes and
  // lessons (curated) and for recent history.
  const df = new Map()
  const docs = all.map((chunk) => {
    const words = tokens(`${chunk.heading} ${chunk.text}`)
    const tf = new Map()
    for (const word of words) tf.set(word, (tf.get(word) ?? 0) + 1)
    for (const word of new Set(words)) df.set(word, (df.get(word) ?? 0) + 1)
    return { chunk, tf, length: words.length || 1 }
  })
  const avg = docs.reduce((sum, d) => sum + d.length, 0) / docs.length
  const now = Date.now()
  const scored = docs
    .map(({ chunk, tf, length }) => {
      let score = 0
      for (const term of terms) {
        const f = tf.get(term) ?? 0
        if (!f) continue
        const idf = Math.log(1 + (docs.length - (df.get(term) ?? 0) + 0.5) / ((df.get(term) ?? 0) + 0.5))
        score += idf * ((f * 2.2) / (f + 1.2 * (0.25 + 0.75 * (length / avg))))
      }
      if (score === 0 && chunk.text.toLowerCase().includes(query.toLowerCase())) score = 1
      if (score === 0) return null
      if (chunk.kind === "note" || chunk.kind === "lesson") score *= 1.3
      if (chunk.kind === "task") score *= 1.2
      const ageDays = (now - chunk.mtime) / 86_400_000
      score *= 1 + 0.3 * Math.exp(-ageDays / 14)
      return { chunk, score }
    })
    .filter(Boolean)
    .sort((a, b) => b.score - a.score)
    .slice(0, limit)
  if (scored.length === 0) {
    return `Nothing in memory matches "${query}". Searched ${all.length} sections in ${memoryFiles(root, scope).length} files.`
  }
  return scored
    .map(({ chunk, score }) => {
      const where = chunk.file.startsWith(root) ? relative(root, chunk.file) : chunk.file.replace(HOME, "~")
      const title = chunk.heading ? ` (${chunk.heading})` : ""
      return `## ${where}:${chunk.line}${title}  [${chunk.kind}, score ${score.toFixed(1)}]\n${chunk.text}`
    })
    .join("\n\n")
}

// --------------------------------------------------------------- remember

const KINDS = {
  fact: "Facts",
  decision: "Decisions",
  lesson: "Lessons",
  bug: "Bugs and their real causes",
  command: "Commands that work",
  preference: "User preferences",
  failed: "Approaches that failed",
}

function remember(args) {
  const text = String(args?.text ?? "").replace(/\s+\n/g, "\n").trim()
  if (!text) throw new Error("text is required")
  const kind = KINDS[args?.kind] ? args.kind : "fact"
  const globalScope = args?.scope === "global"
  const root = projectRoot(args?.directory)
  const file = globalScope ? join(ensureDir(GLOBAL_DIR), kind === "lesson" ? "lessons.md" : "notes.md") : join(ensureDir(mistyDir(root)), "notes.md")
  let content = readText(file)
  const line = `- ${text.replace(/\n/g, "\n  ")} _(${today()})_`
  if (content.includes(`- ${text.split("\n")[0]}`)) return `Already remembered in ${file.replace(HOME, "~")}.`
  const heading = `## ${KINDS[kind]}`
  if (!content.trim()) {
    content = globalScope
      ? `# Misty memory\n\nLessons and notes that apply to every project. Edit freely.\n`
      : `# Project memory\n\nWritten by the agent with misty_remember; edit freely. Searched with misty_recall.\n`
  }
  if (content.includes(heading)) {
    const at = content.indexOf(heading) + heading.length
    const next = content.indexOf("\n## ", at)
    const insertAt = next === -1 ? content.length : next
    content = `${content.slice(0, insertAt).replace(/\s*$/, "")}\n${line}\n${content.slice(insertAt)}`
  } else {
    content = `${content.replace(/\s*$/, "")}\n\n${heading}\n${line}\n`
  }
  writeFileSync(file, content)
  return `Saved to ${file.replace(HOME, "~")} under "${KINDS[kind]}".`
}

// --------------------------------------------------------------- task

function readTask(file) {
  const text = readText(file)
  const goal = /^# (.+)$/m.exec(text)?.[1] ?? ""
  const steps = []
  for (const match of text.matchAll(/^- \[( |x|~|!)\] (.+)$/gm)) {
    steps.push({ status: { " ": "todo", x: "done", "~": "doing", "!": "blocked" }[match[1]], text: match[2] })
  }
  const notes = text.split("\n## Notes\n")[1]?.trim() ?? ""
  return { goal, steps, notes }
}

function writeTask(file, task) {
  const mark = { todo: " ", done: "x", doing: "~", blocked: "!" }
  const body = [
    `# ${task.goal || "Current task"}`,
    "",
    `_Updated ${today()} ${clock()}. Kept by misty_task; survives compaction and new sessions._`,
    "",
    ...task.steps.map((step) => `- [${mark[step.status] ?? " "}] ${step.text}`),
    "",
    "## Notes",
    task.notes || "",
    "",
  ].join("\n")
  writeFileSync(file, body)
}

function taskTool(args) {
  const root = projectRoot(args?.directory)
  const file = join(ensureDir(mistyDir(root)), "task.md")
  const action = args?.action ?? "get"
  let task = readTask(file)
  if (action === "set") {
    const steps = Array.isArray(args?.steps) ? args.steps : []
    task = {
      goal: String(args?.goal ?? task.goal ?? "").trim(),
      steps: steps.map((step) =>
        typeof step === "string" ? { status: "todo", text: step } : { status: step?.status ?? "todo", text: String(step?.text ?? "") },
      ).filter((step) => step.text),
      notes: String(args?.note ?? "").trim(),
    }
    writeTask(file, task)
  } else if (action === "update") {
    const index = Number.isInteger(args?.step) ? args.step - 1 : -1
    if (index >= 0 && index < task.steps.length && args?.status) task.steps[index].status = args.status
    if (args?.add) task.steps.push({ status: "todo", text: String(args.add) })
    if (args?.note) task.notes = `${task.notes ? `${task.notes}\n` : ""}- ${today()} ${clock()} ${String(args.note).trim()}`
    writeTask(file, task)
  } else if (action === "clear") {
    writeFileSync(file, "")
    return "Task cleared."
  }
  if (!task.goal && task.steps.length === 0) return "No task saved. Use action \"set\" with a goal and steps for work that takes more than a few steps."
  const done = task.steps.filter((s) => s.status === "done").length
  return `${readText(file).trim()}\n\n(${done}/${task.steps.length} done; file ${relative(root, file)})`
}

// --------------------------------------------------------------- map

const SKIP_DIRS = new Set([
  ".git", "node_modules", ".dart_tool", "build", "dist", "out", ".next", ".gradle", ".idea", "target",
  "__pycache__", ".venv", "venv", ".misty", ".cache", "Pods", ".pub-cache", "coverage", ".turbo",
])
const LANG = {
  ".dart": "Dart", ".js": "JavaScript", ".mjs": "JavaScript", ".cjs": "JavaScript", ".jsx": "JavaScript",
  ".ts": "TypeScript", ".tsx": "TypeScript", ".py": "Python", ".kt": "Kotlin", ".java": "Java", ".go": "Go",
  ".rs": "Rust", ".c": "C", ".h": "C", ".cc": "C++", ".cpp": "C++", ".hpp": "C++", ".swift": "Swift",
  ".rb": "Ruby", ".php": "PHP", ".sh": "Shell", ".bash": "Shell", ".html": "HTML", ".css": "CSS",
  ".scss": "CSS", ".md": "Markdown", ".json": "JSON", ".yaml": "YAML", ".yml": "YAML", ".toml": "TOML",
  ".gradle": "Gradle", ".kts": "Kotlin", ".sql": "SQL", ".lua": "Lua", ".glsl": "GLSL",
}
const SYMBOL = [
  /^\s*(?:abstract\s+|sealed\s+|final\s+|base\s+)*(?:class|mixin|enum|extension|typedef)\s+([A-Za-z_]\w*)/, // Dart, TS, Java, Kotlin
  /^\s*(?:export\s+)?(?:default\s+)?(?:async\s+)?function\s*\*?\s*([A-Za-z_$][\w$]*)/, // JS/TS
  /^\s*(?:export\s+)?(?:const|let|var)\s+([A-Za-z_$][\w$]*)\s*=\s*(?:async\s*)?(?:\([^)]*\)|[A-Za-z_$][\w$]*)\s*=>/, // arrow fns
  /^\s*(?:export\s+)?(?:interface|type)\s+([A-Za-z_$][\w$]*)/, // TS
  /^\s*(?:async\s+)?def\s+([A-Za-z_]\w*)/, // Python
  /^\s*class\s+([A-Za-z_]\w*)/, // Python/others
  /^\s*(?:pub(?:\([^)]*\))?\s+)?(?:async\s+)?fn\s+([A-Za-z_]\w*)/, // Rust
  /^\s*func\s+(?:\([^)]*\)\s*)?([A-Za-z_]\w*)/, // Go
  /^\s*(?:(?:public|private|protected|internal|open|override|suspend|static|inline)\s+)*fun\s+(?:<[^>]+>\s*)?([A-Za-z_]\w*)/, // Kotlin
  /^\s*(?:(?:static|final|const|external|override|public|private|protected|virtual|inline)\s+)*[A-Za-z_][\w<>,?\[\]. ]*\s+([A-Za-z_]\w*)\s*\([^;]*\)\s*(?:async\s*\*?|sync\s*\*)?\s*(?:\{|=>)/, // Dart/Java/C methods
  /^([A-Za-z_][\w-]*)\s*\(\)\s*\{/, // shell functions
]

function buildIndex(root) {
  const files = []
  const symbols = []
  let scanned = 0
  const walk = (dir, depth) => {
    if (depth > 12 || scanned > 20_000) return
    let names
    try {
      names = readdirSync(dir, { withFileTypes: true })
    } catch {
      return
    }
    for (const entry of names) {
      if (scanned > 20_000) return
      const full = join(dir, entry.name)
      if (entry.isDirectory()) {
        if (!SKIP_DIRS.has(entry.name) && (!entry.name.startsWith(".") || entry.name === ".github")) walk(full, depth + 1)
        continue
      }
      if (!entry.isFile()) continue
      scanned++
      const ext = extname(entry.name).toLowerCase()
      const lang = LANG[ext]
      let size = 0
      try {
        size = statSync(full).size
      } catch {}
      const rel = relative(root, full)
      files.push({ path: rel, lang: lang ?? "", size })
      if (!lang || size > 512_000 || ["Markdown", "JSON", "YAML", "TOML", "CSS", "HTML"].includes(lang)) continue
      const lines = readText(full, 600_000).split("\n")
      lines.forEach((line, index) => {
        if (line.length > 300) return
        for (const pattern of SYMBOL) {
          const match = pattern.exec(line)
          if (match && !["if", "for", "while", "switch", "return", "catch", "else", "new", "await", "throw", "case"].includes(match[1])) {
            symbols.push({ name: match[1], path: rel, line: index + 1, text: line.trim().slice(0, 140) })
            break
          }
        }
      })
    }
  }
  walk(root, 0)
  const index = { root, built: new Date().toISOString(), files, symbols }
  try {
    writeFileSync(join(ensureDir(mistyDir(root)), "index.json"), JSON.stringify(index))
  } catch {}
  return index
}

function loadIndex(root, refresh) {
  const file = join(mistyDir(root), "index.json")
  if (!refresh && existsSync(file)) {
    try {
      const index = JSON.parse(readFileSync(file, "utf8"))
      const age = Date.now() - Date.parse(index.built)
      if (age < 30 * 60_000) return index
    } catch {}
  }
  return buildIndex(root)
}

function summary(index) {
  const byLang = new Map()
  const byDir = new Map()
  for (const file of index.files) {
    if (file.lang) byLang.set(file.lang, (byLang.get(file.lang) ?? 0) + 1)
    const top = file.path.includes("/") ? file.path.split("/")[0] + "/" : "(root)"
    byDir.set(top, (byDir.get(top) ?? 0) + 1)
  }
  const entry = index.files
    .map((f) => f.path)
    .filter((p) => /(^|\/)(main\.(dart|py|go|rs|ts|js)|index\.(ts|js|mjs|html)|app\.(py|js|ts)|package\.json|pubspec\.yaml|Cargo\.toml|go\.mod|pyproject\.toml|Makefile|README\.md|AGENTS\.md)$/.test(p))
    .slice(0, 25)
  const largest = [...index.files].filter((f) => f.lang && f.lang !== "JSON").sort((a, b) => b.size - a.size).slice(0, 10)
  return [
    `# Project map: ${index.root}`,
    `${index.files.length} files, ${index.symbols.length} symbols (indexed ${index.built}).`,
    "",
    "Languages: " + [...byLang].sort((a, b) => b[1] - a[1]).map(([l, n]) => `${l} ${n}`).join(", "),
    "",
    "Top-level folders:",
    ...[...byDir].sort((a, b) => b[1] - a[1]).slice(0, 25).map(([d, n]) => `- ${d} (${n} files)`),
    "",
    "Entry points and manifests:",
    ...entry.map((p) => `- ${p}`),
    "",
    "Largest source files:",
    ...largest.map((f) => `- ${f.path} (${Math.round(f.size / 1024)} KB)`),
    "",
    'Ask map with a query (a class, function, file or word) to find definitions: {"query": "LinuxRuntime"}.',
  ].join("\n")
}

function mapTool(args) {
  const root = projectRoot(args?.directory)
  const index = loadIndex(root, args?.refresh === true)
  const query = String(args?.query ?? "").trim().toLowerCase()
  if (!query) return summary(index)
  const limit = Math.min(Math.max(Number.isInteger(args?.limit) ? args.limit : 30, 1), 100)
  const exact = index.symbols.filter((s) => s.name.toLowerCase() === query)
  const partial = index.symbols.filter((s) => s.name.toLowerCase() !== query && s.name.toLowerCase().includes(query))
  const files = index.files.filter((f) => f.path.toLowerCase().includes(query)).slice(0, 15)
  const lines = []
  for (const s of [...exact, ...partial].slice(0, limit)) lines.push(`- ${s.path}:${s.line}  ${s.text}`)
  const out = []
  if (lines.length) out.push(`Definitions matching "${query}":`, ...lines)
  if (files.length) out.push("", `Files matching "${query}":`, ...files.map((f) => `- ${f.path}${f.lang ? ` (${f.lang})` : ""}`))
  if (!out.length) out.push(`No symbol or file matches "${query}". Try a shorter word, or rg -n "${query}" for text matches.`)
  return out.join("\n")
}

// --------------------------------------------------------------- protocol

const dirProp = { type: "string", description: "Project directory (defaults to the current project)." }
const TOOLS = [
  {
    name: "think",
    description: [
      "Think through a hard problem one step at a time before acting or answering.",
      "Use it for multi-step debugging, design decisions, unclear requirements, plans",
      "with many parts, and anything where a first idea may be wrong. Each call records",
      "one thought: raise or lower totalThoughts as you learn, revise a step",
      "(isRevision + revisesThought), branch into an alternative (branchFromThought +",
      "branchId), state hypotheses and test them against evidence. Keep",
      "nextThoughtNeeded true until the conclusion is verified.",
    ].join(" "),
    inputSchema: {
      type: "object",
      properties: {
        thought: { type: "string" },
        nextThoughtNeeded: { type: "boolean" },
        thoughtNumber: { type: "integer", minimum: 1 },
        totalThoughts: { type: "integer", minimum: 1 },
        isRevision: { type: "boolean" },
        revisesThought: { type: "integer", minimum: 1 },
        branchFromThought: { type: "integer", minimum: 1 },
        branchId: { type: "string" },
        needsMoreThoughts: { type: "boolean" },
      },
      required: ["thought", "nextThoughtNeeded", "thoughtNumber", "totalThoughts"],
    },
    run: think,
  },
  {
    name: "recall",
    description:
      "Search what earlier sessions learned before you start a non-trivial task or when something feels familiar: project notes (facts, decisions, commands, bug causes, failed approaches), lessons that apply everywhere, the saved task list and day-by-day session history. Returns the best-matching sections with file:line.",
    inputSchema: {
      type: "object",
      properties: {
        query: { type: "string", description: "A few keywords: names, errors, features." },
        scope: { type: "string", enum: ["all", "project", "global"] },
        limit: { type: "integer", minimum: 1, maximum: 25 },
        directory: dirProp,
      },
      required: ["query"],
    },
    run: recall,
  },
  {
    name: "remember",
    description:
      "Save something a future session should know: a fact about the project, a decision and why, a lesson (what to do differently next time), the real cause of a bug, a command that builds or tests, a user preference, or an approach that failed. One clear sentence or two; no secrets. Use scope global for lessons that apply to every project.",
    inputSchema: {
      type: "object",
      properties: {
        text: { type: "string" },
        kind: { type: "string", enum: Object.keys(KINDS) },
        scope: { type: "string", enum: ["project", "global"] },
        directory: dirProp,
      },
      required: ["text"],
    },
    run: remember,
  },
  {
    name: "task",
    description:
      "Keep a long task's plan on disk so it survives context compaction and new sessions. set: goal + steps (strings). update: step (1-based) + status (todo, doing, done, blocked), add (new step) or note. get: show it. clear: when finished.",
    inputSchema: {
      type: "object",
      properties: {
        action: { type: "string", enum: ["get", "set", "update", "clear"] },
        goal: { type: "string" },
        steps: { type: "array", items: { type: "string" } },
        step: { type: "integer", minimum: 1 },
        status: { type: "string", enum: ["todo", "doing", "done", "blocked"] },
        add: { type: "string" },
        note: { type: "string" },
        directory: dirProp,
      },
      required: ["action"],
    },
    run: taskTool,
  },
  {
    name: "map",
    description:
      "Understand a repository fast. Without a query: languages, top folders, entry points and largest files. With a query (class, function, file name or word): where it is defined, as file:line. Cheaper than reading many files; refresh after big changes.",
    inputSchema: {
      type: "object",
      properties: {
        query: { type: "string" },
        refresh: { type: "boolean" },
        limit: { type: "integer", minimum: 1, maximum: 100 },
        directory: dirProp,
      },
    },
    run: mapTool,
  },
]

function send(message) {
  process.stdout.write(JSON.stringify(message) + "\n")
}

function handle(request) {
  const { id, method, params } = request
  const isRequest = id !== undefined && id !== null
  switch (method) {
    case "initialize":
      return send({
        jsonrpc: "2.0",
        id,
        result: {
          protocolVersion: params?.protocolVersion ?? "2025-06-18",
          capabilities: { tools: {} },
          serverInfo: { name: "misty", version: "2.0.0" },
        },
      })
    case "tools/list":
      return send({
        jsonrpc: "2.0",
        id,
        result: { tools: TOOLS.map(({ name, description, inputSchema }) => ({ name, description, inputSchema })) },
      })
    case "tools/call": {
      const tool = TOOLS.find((t) => t.name === params?.name)
      if (!tool) return send({ jsonrpc: "2.0", id, error: { code: -32602, message: `Unknown tool: ${params?.name}` } })
      try {
        return send({ jsonrpc: "2.0", id, result: { content: [{ type: "text", text: tool.run(params.arguments ?? {}) }] } })
      } catch (error) {
        return send({ jsonrpc: "2.0", id, result: { content: [{ type: "text", text: `Error: ${error.message}` }], isError: true } })
      }
    }
    case "ping":
      return send({ jsonrpc: "2.0", id, result: {} })
    default:
      if (isRequest) send({ jsonrpc: "2.0", id, error: { code: -32601, message: `Method not found: ${method}` } })
  }
}

createInterface({ input: process.stdin }).on("line", (line) => {
  if (!line.trim()) return
  let request
  try {
    request = JSON.parse(line)
  } catch {
    return send({ jsonrpc: "2.0", id: null, error: { code: -32700, message: "Parse error" } })
  }
  try {
    handle(request)
  } catch (error) {
    if (request?.id !== undefined) send({ jsonrpc: "2.0", id: request.id, error: { code: -32603, message: String(error?.message ?? error) } })
  }
})

