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
// 4. Skill routing: each request is scored against every skill's signals;
//    the few that fit (and the skills they depend on) are named, with the
//    reviewer subagents to use, and complex requests get a work protocol.
// 5. Self-check: when the agent stops after changing files on a request with
//    several asks, a repair or a list of rules, it is asked once to prove it
//    before it hands back.
// 6. Test gate: when files changed after the last passing test run, or no
//    longer parse, the agent is told so instead of being believed.
//
// Installed by Misty OS Settings > Smart Mode and removed when it is turned
// off. It only uses Node built-ins, and every hook swallows its own errors so
// it can never break a tool call.
import { execFile, spawnSync } from "node:child_process"
import { appendFileSync, existsSync, mkdirSync, readdirSync, readFileSync, statSync, unlinkSync, writeFileSync } from "node:fs"
import { homedir } from "node:os"
import { isAbsolute, join, relative, resolve } from "node:path"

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
  "needs in the project notes.",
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
    mind()
      ? "Use it, but verify anything that may have changed. Search older sessions with misty_recall; save new durable facts with misty_remember."
      : "Use it, but verify anything that may have changed. Older sessions are in .misty/history (rg WORD .misty/history); save a new durable fact as a line in .misty/notes.md.",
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

// Each skill has weighted signals: a strong signal alone selects it, weak
// ones only together. Scores, not first-match, so "the login page is slow"
// picks performance over UI, and one stray word does not drag a skill in.
// [skill, why, [[pattern, weight], ...]]
const SIGNALS = [
  ["misty-reference-match", "the user gave a reference to match", [
    [/\b(reference|mock-?ups?|pixel[- ]perfect)\b/, 3],
    [/\b(looks? (exactly )?like|match(es|ing)?|same as|copy) (this|the|that|my|these|those)\b/, 3],
    [/\b(screenshot|image|picture|photo|design) (attached|below|above)\b/, 2],
  ]],
  ["misty-ocr", "text to read from a picture", [
    [/\b(ocr|extract (the )?text|read (the )?text|copy (the )?text (from|out of))\b/, 3],
    [/\btext (from|in|on) (this|the|that|an?) (image|screenshot|photo|picture)\b/, 3],
  ]],
  ["misty-performance", "speed or memory", [
    [/\b(slow(er|ly)?|laggy|lag|jank|stutter(s|ing)?|freez(e|es|ing)|memory leak|out of memory|oom)\b/, 3],
    [/\b(perf(ormance)?|optimi[sz]e|faster|speed( it)? up|fps|startup time|takes? (too )?long|instant(ly)?)\b/, 2],
    [/\b(ram|cpu|battery|profil(e|ing)|benchmark)\b/, 1],
  ]],
  ["misty-security", "security-sensitive work", [
    [/\b(vulnerab\w*|exploit|cve-\d+|xss|csrf|sql injection|path traversal|security (review|audit|hole|bug))\b/, 3],
    [/\b(secure|secret|password|credential|api key|token|auth(entication|orization)?|login|permission|encrypt\w*|sanitiz\w*)\b/, 1],
  ]],
  ["misty-flutter", "Flutter/Dart code", [
    [/\b(flutter|pubspec|riverpod|cupertino)\b/, 3],
    [/\b(dart|widget|bloc|material ?3)\b/, 1],
    [/\.dart\b/, 3],
  ]],
  ["misty-architecture", "a design or structural decision", [
    [/\b(architect(ure)?|system design|re-?architect|restructur\w*|data model|schema design|monorepo)\b/, 3],
    [/\b(design (the|a|an) (system|api|schema|database|backend)|boundar(y|ies)|modulari[sz]\w*|layer(ing|s))\b/, 2],
  ]],
  ["misty-experiment", "options to try and measure", [
    [/\b(experiment|prototype|spike|a\/b test|which (one )?is (faster|better)|compare (approaches|options|libraries))\b/, 3],
    [/\b(try (out )?(a few|several|different)|benchmark)\b/, 2],
  ]],
  ["misty-eval", "measuring the agent itself", [
    [/\b(misty-eval|eval lab|evals?|agent (benchmark|score)|test collection)\b/, 3],
  ]],
  ["misty-debugging", "something is broken", [
    [/\b(bug|crash(es|ed|ing)?|traceback|stack ?trace|exception|segfault|not working|doesn'?t work|won'?t (start|open|run|build|load)|broken|white (box|screen)|blank (screen|window)|stuck|hang(s|ing)?)\b/, 3],
    [/\b(error|fails?|failing|failure|wrong|regression)\b/, 2],
  ]],
  ["misty-ui-polish", "visual/UI work", [
    [/\b(ui|ux|layout|css|ugly|polish|redesign|dark mode|light mode|figma|animation|animate)\b/, 2],
    [/\b(design|style|styling|theme|button|screen|page|icon|macos|ios|windows 11|look(s)? (bad|good|nice|better))\b/, 1],
  ]],
  ["misty-tdd", "tests", [
    [/\b(write|add|fix) (a |the |some )?(unit |integration )?tests?\b/, 3],
    [/\b(tests?|testing|coverage|tdd|regression test)\b/, 1],
  ]],
  ["misty-big-changes", "a large change", [
    [/\b(refactor\w*|migrat(e|ion)|rewrite|port (it|this|the app) to|upgrade (to|the) \w+ \d)\b/, 3],
    [/\b(across the (code|project|repo)|every (file|screen|app)|whole (app|project|codebase))\b/, 2],
  ]],
  ["misty-research", "facts to look up", [
    [/\b(research|look (it )?up|latest version|release notes|documentation for|docs for)\b/, 3],
    [/\b(which (library|tool|framework|package)|best (way|library|tool|practice)|latest|current(ly)?|is there a)\b/, 1],
  ]],
  ["misty-git-github", "GitHub or CI", [
    [/\b(github|pull request|ci|actions|workflow run|merge|rebase|release)\b/, 2],
    [/\b(commit|push|branch|\bpr\b|apk build)\b/, 1],
  ]],
]
const THRESHOLD = 3
const MAX_SKILLS = 5

// Skills that make another one work: loaded together, if installed.
const DEPENDS = {
  "misty-reference-match": ["misty-ui-polish", "misty-screenshots"],
  "misty-ui-polish": ["misty-screenshots"],
  "misty-debugging": ["misty-verify-loop"],
  "misty-big-changes": ["misty-plan-first"],
  "misty-performance": ["misty-verify-loop"],
}

// Who should review the work when it is done, by what it touched. Only
// offered when the user asks for a review or audit: a subagent costs a whole
// second session, and in the evals a reviewer that hung after verified work
// burned the rest of the time limit. A self-review of the diff is the default.
const ASKED_FOR_REVIEW = /\b(review|audit|second opinion|double[- ]?check|fresh eyes|pen ?test)\b/
const REVIEWERS = {
  "misty-security": ["misty-auditor", "security review of the change"],
  "misty-performance": ["misty-perf", "measure the change"],
  "misty-ui-polish": ["misty-visual-qa", "compare screenshots with the request"],
  "misty-reference-match": ["misty-visual-qa", "compare screenshots with the references"],
  "misty-architecture": ["misty-architect", "review the design before building it"],
}

const PAST = /\b(last time|yesterday|earlier|before|previous(ly)?|we (did|discussed|decided|tried)|you (said|did|made|told)|like (we|you) did|again|remember)\b/
const ACTION = /\b(add|make|fix|build|create|change|remove|delete|replace|implement|update|move|rename|support|show|hide|test|get rid of|redesign|improve|refactor|port|write|set up|configure|deploy|merge|publish)\b/

/**
 * Whether the misty_* tools are there. The browser edition runs in an emulated
 * computer without room for their server; the same files are used by hand.
 */
const mind = () => existsSync(join(CONFIG_DIR, "mcp", "misty-mind.mjs"))

/** That computer is about fifty times slower than a real one. */
const SLOW = process.env.MISTY_SLOW_COMPUTER === "1"
const SLOW_NOTE =
  "This computer is emulated and starting a program takes seconds: put all checks into one script, use at most 200 random inputs, and run it as few times as you can."

const skillExists = new Map()
function installed(skill) {
  if (!skillExists.has(skill)) skillExists.set(skill, existsSync(join(CONFIG_DIR, "skills", skill, "SKILL.md")))
  return skillExists.get(skill)
}

/** How many separate things a request asks for, roughly. */
function countAsks(text) {
  const pieces = text
    .split(/\n+|(?<=[.?!])\s+|;\s+|\s+(?:and also|also|then|plus)\s+/i)
    .map((p) => p.trim())
    .filter((p) => p.length > 8 && ACTION.test(p.toLowerCase()))
  return pieces.length
}

/**
 * Reads one request: the skills that fit (scored, with dependencies, only
 * installed ones), the reviewers to use, and how complex it is.
 */
function classify(text, imageCount) {
  const lower = text.toLowerCase()
  const scores = new Map()
  const why = new Map()
  for (const [skill, reason, signals] of SIGNALS) {
    let score = 0
    for (const [pattern, weight] of signals) if (pattern.test(lower)) score += weight
    if (score > 0) {
      scores.set(skill, score)
      why.set(skill, reason)
    }
  }
  if (imageCount > 0) {
    const ref = /\b(like|match|same|copy|reference|design|look|style|this|these)\b/.test(lower)
    const ocr = /\b(text|say|says|read|ocr|error|message)\b/.test(lower)
    if (ref) {
      scores.set("misty-reference-match", (scores.get("misty-reference-match") ?? 0) + 3)
      why.set("misty-reference-match", "images were attached as a reference")
    }
    if (ocr) {
      scores.set("misty-ocr", (scores.get("misty-ocr") ?? 0) + 3)
      why.set("misty-ocr", "text to read from the attached image")
    }
  }
  const asks = countAsks(text)
  const complexity = (text.length > 1200 ? 2 : text.length > 500 ? 1 : 0) + (asks >= 6 ? 2 : asks >= 3 ? 1 : 0) +
    (scores.size >= 3 ? 1 : 0) + (imageCount > 0 ? 1 : 0)
  const complex = complexity >= 2
  if (complex) {
    scores.set("misty-think", 99)
    why.set("misty-think", `a long request with about ${asks} separate asks`)
  }
  const ranked = [...scores.entries()]
    .filter(([skill, score]) => score >= THRESHOLD && installed(skill))
    .sort((a, b) => b[1] - a[1])
    .map(([skill]) => skill)
  const picks = []
  const add = (skill, reason) => {
    if (picks.length < MAX_SKILLS && !picks.some((p) => p[0] === skill) && installed(skill)) picks.push([skill, reason])
  }
  for (const skill of ranked) {
    add(skill, why.get(skill))
    for (const dep of DEPENDS[skill] ?? []) add(dep, `needed by ${skill}`)
  }
  const reviewers = []
  if (ASKED_FOR_REVIEW.test(lower)) {
    for (const [skill] of picks) {
      const r = REVIEWERS[skill]
      if (r && !reviewers.some((x) => x[0] === r[0])) reviewers.push(r)
    }
    if (!reviewers.length) reviewers.push(["misty-reviewer", "fresh-eyes review of the diff"])
  }
  return { picks, reviewers, complex, asks, past: PAST.test(lower), imageCount }
}

// How hard the model should think about a request, best level first. Models
// name their levels differently (OpenCode lists them as "variants"), and many
// have none. Left alone, the free DeepSeek model spent about 1,400 thinking
// tokens on a four-part task in the evals and got one part wrong.
const EFFORT = {
  complex: ["max", "xhigh", "high"],
  work: ["high", "medium"],
  // After a reply that was cut off (see CUT_NOTE).
  short: ["low", "minimal", "none", "medium"],
}
const WORK = /\b(fix|add|build|make|create|write|implement|change|update|refactor|rename|test|debug|why|error|bug|fail|broken|crash|optimi[sz]e|design|plan|review|compare)\w*\b/

/** "complex", "work" or null (small talk and quick questions). */
function effortFor(text, c) {
  if (c.complex || c.asks >= 4) return "complex"
  if (c.picks.length || c.asks >= 2 || c.imageCount || text.length > 160 || WORK.test(text.toLowerCase())) return "work"
  return null
}

/** The model's own settings for [effort], or null when it has no such level. */
function effortOptions(variants, effort) {
  if (!effort || !variants || typeof variants !== "object") return null
  for (const name of EFFORT[effort]) if (variants[name]) return variants[name]
  return null
}

const complexProtocol = () => [
  "## This is a complex request: work like this",
  `1. Write every ask (and implied ask) down before editing: as todos, or ${mind() ? "with misty_task" : "in .misty/task.md"} when there is no todo tool. Read only the code they touch.`,
  "2. One ask at a time: change it, run the cheapest real check, read the output, then mark it done.",
  "3. A check that fails twice the same way: change approach instead of retrying.",
  "4. Finish with a self-review: re-read the request and `git diff`, fix what is off. No reviewer subagent unless the user asked for one.",
  "Keep thinking short and concrete; spend the effort on checks, not on long deliberation.",
].join("\n")

/** The routing note for one user message, or "" when nothing stands out. */
function routeNote(text, imageCount) {
  const c = classify(text, imageCount)
  const lines = []
  if (c.picks.length) {
    lines.push("## Skills that fit this request")
    lines.push("Load these with the skill tool before you start (skip any that turn out not to fit; do not load unrelated skills):")
    for (const [skill, why] of c.picks) lines.push(`- ${skill}: ${why}`)
  }
  if (c.reviewers.length) {
    lines.push("When the work is done, review it with these subagents (task tool):")
    for (const [agent, why] of c.reviewers) lines.push(`- ${agent}: ${why}`)
  }
  if (c.complex) lines.push(complexProtocol())
  if (c.imageCount > 0) lines.push(`The user attached ${c.imageCount} image${c.imageCount > 1 ? "s" : ""}: look at every one closely before deciding anything.`)
  if (c.past) lines.push(mind()
    ? "The user refers to earlier work: search it with misty_recall before answering from guesswork."
    : "The user refers to earlier work: search .misty/history with rg before answering from guesswork.")
  return lines.join("\n")
}

// --------------------------------------------------------- self-check loop

/** Requests that repair something: the fix must not break its neighbours. */
const REPAIR = /\b(fix|fixes|bug|bugs|broken|wrong|incorrect|crash(es|ed)?|fails?|error|regression|security|vulnerab\w*|exploit|leak|does(n't| not) work|not working|stop(s|ped)? working)\b/i
const WORDING = /\b(typos?|spelling|wording|grammar|readme|docs?|documentation)\b/i
/** Requests that must not change what comes out: same answers, better code. */
const REWORK = /\b(too slow|slow|faster|speed(s|ed)? up|optimi[sz]e\w*|performance|refactor\w*|clean(s|ed)? up|simplif\w+|split|extract|rewrite|restructure|reorgani[sz]e)\b/i
const isRepair = (text) => (REPAIR.test(text) || REWORK.test(text)) && !WORDING.test(text) && !isSpec(text)

/** Requests to build something to exact rules: a format, a function, a command. */
const BUILD = /\b(implement|write|add|create|build|make|support|parse|function|module|command|returns?)\b/i
const ORDER = /^\W*(please\s+|now\s+|then\s+)?(implement|write|create|build|add)\b/i
// "Implement X. A job that fails..." is a list of rules, not a repair.
const isSpec = (text) =>
  text.length > 250 && BUILD.test(text) && !WORDING.test(text) && (ORDER.test(text) || !(REPAIR.test(text) || REWORK.test(text)))

/** More than a remark: worth a check even when no word gives its kind away. */
const isReal = (text) => text.length > 90 && !WORDING.test(text)

const COMPARE =
  "Run the old version (git show HEAD:FILE, saved outside the project) and yours side by side on five inputs your checks did not cover and that were fine before: a record without a field you now read, unusual but valid forms, another alphabet, text next to what you changed. For a function of plain values, also on a few thousand random inputs. Apart from what was asked, both must give the same result. Where yours is stricter, crashes or differs, narrow the fix."

const RULES = [
  "Go through the request sentence by sentence. For every rule write two checks: an ordinary case and one at its edge (empty, first and last, nested, repeated, unusual but allowed, two rules meeting). Take each expected result from the words of the request, never from what your code prints.",
  "Put them in one script outside the project (/tmp) and run it. Where a standard or an installed library defines the behaviour, compare with that on many inputs instead of trusting your memory.",
  "For every difference reread that sentence, fix the code and not the check, and run them all again. Check too that wrong input gives the error that was asked for, that the caller's data is not changed, and that 100,000 items do not take minutes.",
]

/** Whether one of [files] already held real code in the last commit. */
function changedExisting(files, root) {
  for (const name of files ?? []) {
    const file = isAbsolute(name) ? relative(root, name) : name
    if (!/\.\w+$/.test(file) || file.startsWith("..") || /\.(md|txt|json|ya?ml|lock)$/i.test(file)) continue
    const old = spawnSync("git", ["-C", root, "show", `HEAD:./${file}`], { encoding: "utf8", timeout: 5000, maxBuffer: 1 << 24 })
    // A stub that only waits to be written is not old behaviour.
    if (!old.status && old.stdout.trim().split("\n").length > 8) return true
  }
  return false
}

/**
 * Asked once after the agent stops on a request with several asks, a repair or
 * a list of rules in which it changed files: weaker models often stop with
 * asks half done or untested, with a fix that also breaks input that was fine,
 * or with a rule they read and forgot.
 */
function selfCheckPrompt(asks, complex = true, spec = false, existing = !spec) {
  if (asks < 2 && !complex && spec) {
    return [
      "[Misty self-check] Before you hand this back, test it like someone who wants it to fail:",
      ...RULES.map((rule, i) => `${i + 1}. ${rule}`),
      ...(existing ? [`   What worked before must still work: ${COMPARE}`] : []),
      "4. Then give the final report in at most 6 short lines: what you built, the proof, anything you could not check.",
    ].join("\n")
  }
  if (asks < 2 && !complex) {
    return [
      "[Misty self-check] Before you hand this back, try to break your own fix:",
      `1. ${COMPARE}`,
      "2. Then give the final report in at most 6 short lines: what changed, the proof, anything you could not check.",
    ].join("\n")
  }
  return [
    "[Misty self-check] Before you hand this back:",
    `1. Re-read the user's last request${asks > 1 ? ` (about ${asks} asks)` : ""}. List every ask and mark it done only with evidence from this session (a command and its output, a test result, a screenshot).`,
    "2. For anything not proven: run the real check now (tests, build, run the program on the user's example). Then try what users will: missing or empty fields, options in another order.",
    ...(spec ? [`   Rules in the request: ${RULES[0]}`] : []),
    `3. If you changed how existing code behaves: ${COMPARE}`,
    "4. Read your own diff (git diff) for mistakes: wrong edits, leftovers, broken callers.",
    "5. Fix what is missing or wrong, then give the final report in at most 6 short lines: what changed, the proof, anything you could not check.",
    "If everything is already done and proven, do not redo passing checks or start new work: reply with the final report only.",
  ].join("\n")
}

/** Whether a request in which files changed gets the self-check. */
const wantsSelfCheck = (request) =>
  request && !request.checked && request.edited && (request.complex || request.asks >= 2 || request.repair || request.spec || request.real)

/** The self-check for what was asked and what was really changed. */
function selfCheckFor(request, root) {
  const existing = request.repair || changedExisting(request.files, root)
  const text = selfCheckPrompt(request.asks, request.complex, request.spec || !existing, existing)
  return SLOW ? `${text}\n${SLOW_NOTE}` : text
}

// --------------------------------------------------------------- test gate

const TESTS = /\b(npm|pnpm|yarn|bun)\s+(run\s+)?(t|test)\b|\b(pytest|unittest|vitest|jest|mocha|tox|rspec|phpunit)\b|\bnode\s+--test\b|\b(cargo|go|flutter|dart|swift|mix|make|gradlew?|dotnet|composer)\s+(run\s+)?test\b/

/** The command that runs the project's own tests, or null when it has none. */
function testCommand(root) {
  try {
    const script = JSON.parse(readFileSync(join(root, "package.json"), "utf8")).scripts?.test
    if (script && !/no test specified/.test(script)) return "npm test"
  } catch {}
  const has = (name) => existsSync(join(root, name))
  if (has("Cargo.toml")) return "cargo test"
  if (has("go.mod")) return "go test ./..."
  for (const folder of [".", "tests", "test"]) {
    try {
      const files = readdirSync(join(root, folder)).filter((name) => /^test_.*\.py$|_test\.py$/.test(name))
      if (!files.length) continue
      const pytest = files.some((name) => /\bpytest\b|^def test_/m.test(readFileSync(join(root, folder, name), "utf8")))
      return pytest ? "python3 -m pytest -q" : `python3 -m unittest discover${folder === "." ? "" : ` -s ${folder}`}`
    } catch {}
  }
  return null
}

/**
 * Why Bun, which OpenCode runs on, cannot read [code]: a message, "" when it
 * can, null when there is no Bun to ask. It takes a millisecond where starting
 * Node takes seconds on a phone, and it knows JSX and TypeScript.
 */
function bunError(code, kind) {
  const Transpiler = globalThis.Bun?.Transpiler
  if (!Transpiler) return null
  let first = ""
  for (const loader of { js: ["js", "jsx"], ts: ["ts", "tsx"] }[kind] ?? [kind]) {
    try {
      new Transpiler({ loader }).transformSync(code)
      return ""
    } catch (error) {
      const problem = error?.errors?.[0] ?? error
      first ||= `${String(problem?.message ?? problem).replace(/^BuildMessage: /, "")}${problem?.position?.line ? ` (line ${problem.position.line})` : ""}`
    }
  }
  return first
}

/** The first edited file that no longer parses: "FILE: error", or null. */
function brokenFile(files, root) {
  for (const name of files) {
    const file = isAbsolute(name) ? name : resolve(root, name)
    try {
      if (!existsSync(file)) continue
      if (/\.json$/.test(file)) {
        // Settings files with comments (tsconfig, .vscode) are not plain JSON.
        if (!/tsconfig|jsconfig|\.vscode|devcontainer/.test(file)) JSON.parse(readFileSync(file, "utf8"))
        continue
      }
      const script = /\.[cm]?([jt])s$|\.([jt]sx)$/.exec(file)
      if (script) {
        const code = readFileSync(file, "utf8")
        if (/@flow/.test(code)) continue
        const error = bunError(code, script[1] ? `${script[1]}s` : script[2])
        if (error) return `${name}: ${error}`
        if (error === "") continue
        if (!/\.[cm]?js$/.test(file) || /<\/|\/>/.test(code)) continue // not for node
        // A .js file may be either kind, and node --check lets a broken
        // module pass as "maybe the other kind": it has to parse as one.
        const kinds = /\.mjs$/.test(file) ? ["module"] : /\.cjs$/.test(file) ? ["commonjs"] : ["module", "commonjs"]
        const errors = []
        for (const kind of kinds) {
          const r = spawnSync("node", ["--check", `--input-type=${kind}`, "-"], { input: code, encoding: "utf8", timeout: 10000 })
          if (!r.status) break
          errors.push(String(r.stderr).split("\n").slice(0, 5).join("\n").slice(0, 400))
        }
        if (errors.length === kinds.length) return `${name}: ${errors[0]}`
        continue
      }
      const check = /\.py$/.test(file) ? ["python3", "-c", "import ast,sys; ast.parse(open(sys.argv[1], encoding='utf-8').read(), sys.argv[1])", file]
        : /\.(ba)?sh$/.test(file) ? ["bash", "-n", file] : null
      if (!check) continue
      const r = spawnSync(check[0], check.slice(1), { encoding: "utf8", timeout: 10000 })
      if (r.status) return `${name}: ${String(r.stderr).trim().split("\n").slice(-4).join(" ").slice(0, 400)}`
    } catch (error) {
      if (error instanceof SyntaxError) return `${name}: ${error.message}`
    }
  }
  return null
}

/** Notes what a finished tool call did, for the self-check and the gate. */
function track(request, name, input, result, status) {
  if (!request) return
  request.step = (request.step ?? 0) + 1
  if (/(^|[._-])(edit|write|patch|multiedit|apply_patch)$/i.test(name) || /^(edit|write|patch)/i.test(name)) {
    request.edited = true
    request.lastEdit = request.step
    const file = input?.filePath ?? input?.path ?? input?.file_path
    if (typeof file === "string") (request.files ??= new Set()).add(file)
  } else if (/^(shell|bash)$/i.test(name) && TESTS.test(String(input?.command ?? ""))) {
    const exit = result?.metadata?.exit ?? result?.output?.exitCode
    // Piped into tail or grep, a failing run still exits with 0.
    const text = JSON.stringify(result?.output?.output ?? result?.output ?? "").slice(-4000)
    const failed = /\bnot ok\b|\b[1-9]\d* (failed|failing|failures?|errors?)\b|\bfail(ed)? [1-9]|FAILED|npm ERR!|Traceback/.test(text)
    request.lastTest = { step: request.step, ok: (status ?? "completed") === "completed" && !exit && !failed }
  }
}

/** What to tell an agent that stopped with broken or untested files, or "". */
function gateMessage(request, root) {
  if (!request?.edited || (request.gates ?? 0) >= 2) return ""
  const broken = brokenFile(request.files ?? [], root)
  if (broken) return `[Misty self-check] This file does not parse any more:\n${broken}\nFix it, run it, and then give your report again in at most 6 short lines.`
  const command = testCommand(root)
  if (!command) return ""
  const test = request.lastTest
  if (test?.ok && test.step > (request.lastEdit ?? 0)) return ""
  const why = !test ? "You never ran the project's tests." : test.ok ? "You changed files after your last test run." : "Your last test run failed."
  return `[Misty self-check] ${why} Run \`${command}\` now. If something fails because of your change, fix the code, not the test, and run it again until it passes. A test that failed before you started: say so. Then give your report again in at most 6 short lines.`
}

/**
 * A model that thinks a lot can spend its whole reply on it: the reply is cut
 * off, nothing is written, and asked to go on it starts thinking again. From
 * then on, for this request, it thinks as little as it can and is told to
 * write first.
 */
const CUT_OFF = /hit the output token limit/
const CUT_NOTE = `<misty-cut-off>
Your last reply was cut off before you did anything: thinking used it all up. Do not plan again and do not weigh alternatives.
1. Write the file now, with a tool call, as the most direct version you can: the plain cases first, a TODO for each hard one.
2. Run it on the examples in the request.
3. Then add one hard case at a time, each as a small edit followed by a run.
Keep your thinking under ten lines before each tool call.
</misty-cut-off>`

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


/**
 * OpenCode 1.x (the release the official installer gives today) loads
 * `default.server(input)` and uses these hooks; OpenCode 2.x uses
 * `default.setup(ctx)` below. Both run the same features.
 */
async function server(input) {
  const directory = input?.directory || process.cwd()
  const root = input?.worktree && input.worktree !== "/" ? input.worktree : directory
  const shown = new Set()
  const texts = new Map() // messageID -> latest text of an assistant message
  const roles = new Map() // messageID -> role
  const sessionOf = new Map() // messageID -> sessionID
  const routes = new Map() // sessionID -> routing note for its latest request
  const requests = new Map() // sessionID -> { asks, complex, edited, checked }
  return {
    "experimental.chat.system.transform": async (call, output) => {
      try {
        if (!call?.sessionID || !Array.isArray(output?.system)) return
        mkdirSync(GLOBAL_DIR, { recursive: true })
        writeFileSync(join(GLOBAL_DIR, "last-project"), root)
        const block = memoryBlock(root)
        if (block) output.system.push(block)
        const note = routes.get(call.sessionID)
        if (note) output.system.push(note)
        if (requests.get(call.sessionID)?.cut) output.system.push(CUT_NOTE)
      } catch {
        // Memory is a bonus; never block a request.
      }
    },
    // Think as hard as the request deserves, unless the user picked a level.
    "chat.params": async (call, output) => {
      try {
        if (/^(title|summary|compaction)$/.test(String(call?.agent?.name ?? call?.agent ?? ""))) return
        if (call?.message?.model?.variant || call?.message?.variant) return
        const chosen = effortOptions(call?.model?.variants, requests.get(call?.sessionID)?.effort)
        if (chosen && output) output.options = { ...(output.options ?? {}), ...chosen }
      } catch {
        // The model's default level still works.
      }
    },
    "chat.message": async (call, output) => {
      try {
        const parts = output?.parts ?? []
        const text = parts
          .filter((part) => part?.type === "text" && !part.synthetic && typeof part.text === "string")
          .map((part) => part.text)
          .join("\n")
        if (text.startsWith("[Misty self-check]")) return
        const images = parts.filter((part) => part?.type === "file" && /^image\//.test(String(part.mime || ""))).length
        if (call?.sessionID && (text.trim() || images)) {
          routes.set(call.sessionID, routeNote(text, images))
          const c = classify(text, images)
          requests.set(call.sessionID, { asks: c.asks, complex: c.complex, repair: isRepair(text), spec: isSpec(text), real: isReal(text), edited: false, checked: false,
            effort: effortFor(text, c) })
        }
        if (text.trim()) logHistory(root, "user", text)
      } catch {}
    },
    event: async ({ event }) => {
      try {
        const props = event?.properties ?? {}
        if (event?.type === "message.updated" && props.info?.id) {
          roles.set(props.info.id, props.info.role)
          sessionOf.set(props.info.id, props.info.sessionID)
          const request = props.info.finish === "length" && requests.get(props.info.sessionID)
          if (request) Object.assign(request, { cut: true, effort: "short" })
        } else if (event?.type === "message.part.updated" && props.part?.type === "text" && props.part.messageID) {
          texts.set(props.part.messageID, props.part.text ?? "")
          if (props.part.sessionID) sessionOf.set(props.part.messageID, props.part.sessionID)
        } else if (event?.type === "session.idle" && props.sessionID) {
          let last = ""
          for (const [id, text] of texts) {
            if (sessionOf.get(id) === props.sessionID && roles.get(id) !== "user" && text.trim()) last = text
          }
          for (const [id] of texts) if (sessionOf.get(id) === props.sessionID) texts.delete(id)
          if (last) logHistory(root, "agent", last)
          // Self-check, once per request (see selfCheckPrompt).
          const request = requests.get(props.sessionID)
          const wants = wantsSelfCheck(request)
          const text = wants ? selfCheckFor(request, root) : gateMessage(request, root)
          if (text && input?.client?.session?.prompt) {
            if (wants) request.checked = true
            else request.gates = (request.gates ?? 0) + 1
            input.client.session
              .prompt({ path: { id: props.sessionID }, body: { parts: [{ type: "text", text }] } })
              .catch(() => {})
          }
        }
      } catch {}
    },
    "tool.execute.after": async (call, result) => {
      try {
        track(requests.get(call?.sessionID), String(call?.tool ?? ""), call?.args ?? result?.args, result)
      } catch {}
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

export default {
  id: "misty.smart-mode",
  server,
  async setup(ctx) {
    const directory = ctx?.location?.directory || process.cwd()
    const root = ctx?.location?.worktree && ctx.location.worktree !== "/" ? ctx.location.worktree : directory
    const shown = new Set()
    const texts = new Map() // messageID -> latest text of an assistant message
    const roles = new Map() // messageID -> role
    const sessionOf = new Map() // messageID -> sessionID
    const routes = new Map() // sessionID -> routing note for its latest request
    const requests = new Map() // sessionID -> { asks, complex, edited, checked }

    // Tells the misty MCP tools which project this session is in.
    try {
      mkdirSync(GLOBAL_DIR, { recursive: true })
      writeFileSync(join(GLOBAL_DIR, "last-project"), root)
    } catch {}

    // Hook names still change between 2.x releases; one that is gone must not
    // take the others down with it.
    const hook = async (name, callback) => {
      try {
        await ctx.session.hook(name, callback)
      } catch {}
    }

    // Think as hard as the request deserves, unless the user picked a level.
    // The levels a model has come from OpenCode's own model list.
    const levels = new Map() // provider/model -> its variants, by name
    const variantsOf = async (model) => {
      const key = `${model.providerID}/${model.id}`
      if (!levels.has(key)) {
        let names = {}
        try {
          const answer = await ctx.model.list()
          const all = Array.isArray(answer) ? answer : (answer?.data ?? answer?.models ?? [])
          const info = all.find((m) => m?.id === model.id && (m.providerID ?? m.provider) === model.providerID)
          const found = info?.variants
          names = Array.isArray(found)
            ? Object.fromEntries(found.map((v) => [typeof v === "string" ? v : (v?.id ?? v?.name), v]))
            : (found ?? {})
        } catch {}
        levels.set(key, names)
      }
      return levels.get(key)
    }
    await hook("experimental.model.resolve", async (event) => {
      try {
        if (event?.kind && event.kind !== "primary") return
        // "default" is how 2.x says that no level was picked.
        // The event that says a reply was cut off is a few milliseconds behind.
        await new Promise((done) => setTimeout(done, 30))
        const request = requests.get(event?.sessionID)
        const picked = event?.model?.variant
        if (!event?.model || (picked && picked !== "default" && picked !== request?.level)) return
        const effort = request?.effort
        if (!effort) return
        const variants = await variantsOf(event.model)
        const name = EFFORT[effort].find((n) => variants[n])
        if (name) {
          request.level = name
          event.model = { ...event.model, variant: name }
        }
      } catch {
        // The model's default level still works.
      }
    })

    await hook("context", (event) => {
      try {
        const block = memoryBlock(root)
        if (block) event.system.push({ type: "text", text: block })
        const note = routes.get(event.sessionID)
        if (note) event.system.push({ type: "text", text: note })
        const request = requests.get(event.sessionID)
        // OpenCode asks to go on within milliseconds, before its event about
        // the cut arrives here; its request is the sure sign.
        if (request && !request.cut && CUT_OFF.test(JSON.stringify((event.messages ?? []).at(-1) ?? ""))) {
          Object.assign(request, { cut: true, effort: "short" })
        }
        if (request?.cut) event.system.push({ type: "text", text: CUT_NOTE })
      } catch {
        // Memory is a bonus; never block a request.
      }
    })

    await hook("compaction", (event) => {
      try {
        event.system.push({ type: "text", text: COMPACTION_NOTE })
      } catch {
        // Keep the default compaction if anything goes wrong.
      }
    })

    await hook("prompt", (event) => {
      try {
        const text = String(event?.prompt?.text ?? "")
        const files = Array.isArray(event?.prompt?.files) ? event.prompt.files : []
        const images = files.filter(
          (file) =>
            /^image\//.test(String(file?.mime ?? file?.mediaType ?? "")) ||
            /^data:image\//.test(String(file?.uri ?? file?.url ?? "")),
        ).length
        if (text.startsWith("[Misty self-check]")) return
        if (event?.sessionID && (text.trim() || images)) {
          routes.set(event.sessionID, routeNote(text, images))
          const c = classify(text, images)
          requests.set(event.sessionID, { asks: c.asks, complex: c.complex, repair: isRepair(text), spec: isSpec(text), real: isReal(text), edited: false, checked: false,
            effort: effortFor(text, c) })
        }
        if (text.trim()) logHistory(root, "user", text)
      } catch {}
    })

    // Self-check: once per request, when the agent changed files on a request
    // with several asks or a repair, it is asked to prove it before it stops.
    // Bounded to one check and two rounds of the gate, so it can
    // never loop.
    const selfCheck = async (sessionID) => {
      try {
        const request = requests.get(sessionID)
        if (!wantsSelfCheck(request)) {
          const message = gateMessage(request, root)
          if (!message) return
          request.gates = (request.gates ?? 0) + 1
          await ctx.session.synthetic({ sessionID, text: message })
          return
        }
        // Checking deserves a normal level again, also after a cut-off reply.
        Object.assign(request, { checked: true, cut: false, effort: request.complex ? "complex" : "work" })
        await ctx.session.synthetic({ sessionID, text: selfCheckFor(request, root) })
      } catch {
        // Without the self-check the session simply ends as before.
      }
    }

    const replies = new Map() // sessionID -> latest finished reply (2.6 events)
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
          } else if (event?.type === "session.step.ended" && data.finish === "length") {
            const request = requests.get(data.sessionID)
            if (request) Object.assign(request, { cut: true, effort: "short" })
          } else if (event?.type === "session.text.ended" && data.sessionID && data.text?.trim()) {
            // OpenCode 2.6: finished replies, then the end of the whole run.
            replies.set(data.sessionID, data.text)
          } else if (event?.type === "session.execution.succeeded" && data.sessionID) {
            const last = replies.get(data.sessionID)
            replies.delete(data.sessionID)
            if (last) logHistory(root, "agent", last)
          } else if (event?.type === "session.idle" && (data.sessionID ?? data.sessionId)) {
            const sessionID = data.sessionID ?? data.sessionId
            let last = ""
            for (const [id, text] of texts) {
              if (sessionOf.get(id) === sessionID && roles.get(id) !== "user" && text.trim()) last = text
            }
            for (const [id] of texts) if (sessionOf.get(id) === sessionID) texts.delete(id)
            if (last) logHistory(root, "agent", last)
            await selfCheck(sessionID)
          }
        }
      } catch {
        // The subscription ends when the plugin unloads.
      }
    })()

    // Older 2.x releases announce it through a hook, newer ones as an event.
    await hook("experimental.idle", async (event) => {
      if ((event?.background ?? []).some((work) => work?.sessionID === event.sessionID)) return
      await selfCheck(event?.sessionID)
    })

    await ctx.tool.hook("execute.after", async (event) => {
      try {
        track(requests.get(event?.sessionID), String(event?.tool ?? ""), event?.input, event?.result, event?.status)
      } catch {}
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
