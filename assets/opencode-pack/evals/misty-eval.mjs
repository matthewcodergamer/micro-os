#!/usr/bin/env node
// Misty Eval Lab: measures whether Smart Mode really makes the coding agent
// better, on a fixed collection of unfamiliar coding problems with hidden
// checks the agent never sees.
//
//   misty-eval list
//   misty-eval run [--mode smart|plain|both] [--task ID,ID] [--category C]
//                  [--model provider/model] [--variant high] [--repeat N]
//                  [--resume [RUN]]
//   misty-eval report [RUN] [--failures] [--json]
//   misty-eval show RUN TASK [smart|plain]
//   misty-eval export [--out FILE] [--all]
//   misty-eval new ID
//
// "smart" runs OpenCode with Misty's Smart Mode (skills, memory, tools);
// "plain" runs the same model with only your own opencode.json, so the
// difference between the two is what Smart Mode adds. Results are kept in
// ~/.misty/evals/runs; each run is compared with the previous one so a change
// that makes the agent worse shows up as a regression.
// Installed by Misty OS Smart Mode (rewritten when the app updates).

import { spawn, spawnSync } from "node:child_process"
import fs from "node:fs"
import os from "node:os"
import path from "node:path"
import zlib from "node:zlib"
import { fileURLToPath } from "node:url"

const HOME = os.homedir()
const HERE = path.dirname(fileURLToPath(import.meta.url))
const SUITE = process.env.MISTY_EVAL_SUITE || path.join(HERE, "suite.json")
const BASE = process.env.MISTY_EVAL_HOME || path.join(HOME, ".misty", "evals")
const RUNS = path.join(BASE, "runs")
const WORK = path.join(BASE, "work")
const USER_TASKS = path.join(BASE, "tasks")
const OPENCODE = process.env.MISTY_OPENCODE || "opencode"
const CONFIG = path.join(process.env.XDG_CONFIG_HOME || path.join(HOME, ".config"), "opencode")
const SMART_CONFIG = path.join(CONFIG, "misty-smart-mode.json")
const KEEP_RUNS = 30
const GIT_ENV = { GIT_AUTHOR_NAME: "Misty", GIT_AUTHOR_EMAIL: "eval@misty.local",
  GIT_COMMITTER_NAME: "Misty", GIT_COMMITTER_EMAIL: "eval@misty.local" }

// ---------------------------------------------------------------- helpers
function die(message) {
  console.error(message)
  process.exit(1)
}

function parseArgs(argv) {
  const out = { _: [] }
  for (let i = 0; i < argv.length; i++) {
    const a = argv[i]
    if (!a.startsWith("--")) { out._.push(a); continue }
    const [key, inline] = a.slice(2).split("=", 2)
    if (inline !== undefined) out[key] = inline
    else if (i + 1 < argv.length && !argv[i + 1].startsWith("--")) out[key] = argv[++i]
    else out[key] = true
  }
  return out
}

const pad = (s, n) => String(s).padEnd(n)
const rpad = (s, n) => String(s).padStart(n)
const pct = (a, b) => (b ? Math.round((100 * a) / b) + "%" : "-")
const clip = (s, n) => (s && s.length > n ? s.slice(0, n) + "…" : s || "")
const kTokens = (n) => (n >= 1000 ? (n / 1000).toFixed(n >= 10000 ? 0 : 1) + "k" : String(n || 0))

function git(dir, ...args) {
  return spawnSync("git", ["-C", dir, ...args], { encoding: "utf8", env: { ...process.env, ...GIT_ENV } })
}

function writeTree(base, files) {
  for (const [rel, body] of Object.entries(files)) {
    const target = path.join(base, rel)
    if (!target.startsWith(base + path.sep)) continue
    fs.mkdirSync(path.dirname(target), { recursive: true })
    fs.writeFileSync(target, body)
    if (rel.endsWith(".sh")) fs.chmodSync(target, 0o755)
  }
}

function readTree(dir) {
  const files = {}
  const walk = (d) => {
    for (const entry of fs.readdirSync(d, { withFileTypes: true })) {
      const full = path.join(d, entry.name)
      if (entry.isDirectory()) { if (entry.name !== ".git") walk(full) }
      else if (entry.isFile()) files[path.relative(dir, full)] = fs.readFileSync(full, "utf8")
    }
  }
  if (fs.existsSync(dir)) walk(dir)
  return files
}

// ---------------------------------------------------------------- tasks
function loadTasks() {
  const tasks = []
  if (fs.existsSync(SUITE)) {
    const suite = JSON.parse(fs.readFileSync(SUITE, "utf8"))
    for (const t of suite.tasks) tasks.push({ ...t, source: "built-in" })
  }
  if (fs.existsSync(USER_TASKS)) {
    for (const id of fs.readdirSync(USER_TASKS).sort()) {
      const dir = path.join(USER_TASKS, id)
      const metaFile = path.join(dir, "task.json")
      if (!fs.existsSync(metaFile)) continue
      try {
        const meta = JSON.parse(fs.readFileSync(metaFile, "utf8"))
        tasks.push({ timeout: 600, category: "yours", title: id, ...meta, id, source: "yours", dir })
      } catch (e) {
        console.error(`skipping your task ${id}: bad task.json (${e.message})`)
      }
    }
  }
  return tasks
}

// The hidden checks are packed so a quick look around the disk does not hand
// the agent the answers.
function hiddenFiles(task) {
  if (task.dir) return readTree(path.join(task.dir, "hidden"))
  return JSON.parse(zlib.gunzipSync(Buffer.from(task.hidden, "base64")).toString("utf8"))
}

function repoFiles(task) {
  return task.dir ? readTree(path.join(task.dir, "repo")) : task.repo
}

function selectTasks(all, args) {
  let tasks = all
  if (args.task) {
    const wanted = String(args.task).split(",").map((s) => s.trim())
    const unknown = wanted.filter((id) => !all.some((t) => t.id === id))
    if (unknown.length) die(`unknown task: ${unknown.join(", ")} (see: misty-eval list)`)
    tasks = all.filter((t) => wanted.includes(t.id))
  }
  if (args.category) tasks = tasks.filter((t) => t.category === args.category)
  if (!tasks.length) die("no tasks match")
  return tasks
}

// ---------------------------------------------------------------- modes
function plainConfigHome() {
  // A config folder with only the user's own opencode.json(c): same model and
  // providers (sign-ins live in ~/.local/share and are shared), but no Misty
  // skills, rules, agents, plugins or MCP tools.
  const home = path.join(BASE, "plain-config")
  const dir = path.join(home, "opencode")
  fs.rmSync(dir, { recursive: true, force: true })
  fs.mkdirSync(dir, { recursive: true })
  for (const name of ["opencode.json", "opencode.jsonc", "config.json"]) {
    const src = path.join(CONFIG, name)
    if (fs.existsSync(src)) fs.copyFileSync(src, path.join(dir, name))
  }
  return home
}

function envFor(mode) {
  const env = { ...process.env, OPENCODE_DISABLE_AUTOUPDATE: "1" }
  delete env.OPENCODE_CONFIG_CONTENT
  if (mode === "plain") {
    for (const key of ["OPENCODE_CONFIG", "OPENCODE_CONFIG_DIR", "OPENCODE_ENABLE_EXA",
      "OPENCODE_EXPERIMENTAL_OUTPUT_TOKEN_MAX"]) delete env[key]
    env.XDG_CONFIG_HOME = plainConfigHome()
  } else if (!env.OPENCODE_CONFIG && fs.existsSync(SMART_CONFIG)) {
    // Same settings as /etc/profile.d/misty-smart-mode.sh, for shells that
    // did not load it.
    env.OPENCODE_CONFIG = SMART_CONFIG
    env.OPENCODE_ENABLE_EXA = env.OPENCODE_ENABLE_EXA || "1"
    env.OPENCODE_EXPERIMENTAL_OUTPUT_TOKEN_MAX = env.OPENCODE_EXPERIMENTAL_OUTPUT_TOKEN_MAX || "131072"
  }
  return env
}

function smartInstalled() {
  return fs.existsSync(SMART_CONFIG) || fs.existsSync(path.join(CONFIG, "skills", "misty-think"))
}

// ---------------------------------------------------------------- running
// No output and no finished step for this long means the model never answered.
const STALL_SECONDS = Number(process.env.MISTY_EVAL_STALL_SECONDS) || 300

let majorVersion = null
/** OpenCode's major version: 1 prints "1.19.6", 2 prints "opencode v2.6.7". */
function major() {
  if (majorVersion === null) majorVersion = Number(String(opencodeVersion() || "").match(/(\d+)\.\d+/)?.[1] ?? 1)
  return majorVersion
}

function runAgent({ work, prompt, mode, model, variant, timeout, title, eventsFile }) {
  return new Promise((resolve) => {
    // OpenCode 2 runs in the current folder (no --dir), takes the thinking
    // level as part of the model name, and would otherwise share one
    // background server between all runs.
    const v2 = major() >= 2
    const args = ["run", "--format", "json", "--auto", "--title", title]
    if (v2) args.push("--standalone")
    else args.push("--dir", work)
    if (model) args.push("--model", v2 && variant ? `${model}#${variant}` : model)
    if (variant && !v2) args.push("--variant", variant)
    const started = Date.now()
    // The prompt goes in on stdin: OpenCode quotes a message given as an
    // argument, and stdin keeps newlines and indentation (stack traces) as is.
    const child = spawn(OPENCODE, args, { cwd: work, env: envFor(mode), stdio: ["pipe", "pipe", "pipe"], detached: true })
    child.stdin.on("error", () => {})
    child.stdin.end(prompt + "\n")
    const log = fs.createWriteStream(eventsFile)
    const stats = { sessionID: null, steps: 0, tools: {}, toolErrors: 0, cost: 0,
      tokens: { input: 0, output: 0, reasoning: 0, cacheRead: 0, cacheWrite: 0 }, lastText: "", errors: [] }
    let buffer = ""
    let stderr = ""
    let lastEvent = Date.now()
    const handle = (line) => {
      if (!line.trim()) return
      lastEvent = Date.now()
      log.write(line + "\n")
      let ev
      try { ev = JSON.parse(line) } catch { return }
      stats.sessionID = stats.sessionID || ev.sessionID || ev.part?.sessionID || null
      const part = ev.part || {}
      if (ev.type === "step_finish") {
        stats.steps++
        const t = part.tokens || {}
        stats.tokens.input += t.input || 0
        stats.tokens.output += t.output || 0
        stats.tokens.reasoning += t.reasoning || 0
        stats.tokens.cacheRead += t.cache?.read || 0
        stats.tokens.cacheWrite += t.cache?.write || 0
        stats.cost += part.cost || 0
      } else if (ev.type === "tool_use") {
        const name = part.tool || "tool"
        stats.tools[name] = (stats.tools[name] || 0) + 1
        if (part.state?.status === "error") stats.toolErrors++
        // What it did, so a failure can be explained afterwards.
        const did = part.state?.input || {}
        const target = did.filePath ?? did.path ?? did.command ?? did.pattern ?? did.name ?? JSON.stringify(did)
        ;(stats.trace ??= []).push(`${name} ${clip(String(target).replace(/\s+/g, " "), 200)}`)
      } else if (ev.type === "text" && part.text) {
        stats.lastText = part.text
      } else if (ev.type === "error") {
        stats.errors.push(clip(JSON.stringify(ev.error || ev), 400))
      }
    }
    child.stdout.on("data", (chunk) => {
      buffer += chunk
      let nl
      while ((nl = buffer.indexOf("\n")) >= 0) { handle(buffer.slice(0, nl)); buffer = buffer.slice(nl + 1) }
    })
    child.stderr.on("data", (chunk) => { stderr = (stderr + chunk).slice(-4000) })
    let timedOut = false
    let stalled = false
    const stop = () => {
      try { process.kill(-child.pid, "SIGTERM") } catch {}
      setTimeout(() => { try { process.kill(-child.pid, "SIGKILL") } catch {} }, 5000)
    }
    const timer = setTimeout(() => { timedOut = true; stop() }, timeout * 1000)
    // A model that never answers (no event at all, not one finished step) is
    // a provider stall, not the agent failing the task: stop early so the run
    // can retry it instead of waiting out the whole time limit.
    const watchdog = setInterval(() => {
      if (stats.steps === 0 && Date.now() - lastEvent > STALL_SECONDS * 1000) {
        stalled = true
        timedOut = true
        clearInterval(watchdog)
        stop()
      }
    }, 5000)
    const finish = (code, error) => {
      clearTimeout(timer)
      clearInterval(watchdog)
      handle(buffer)
      log.end()
      if (error) stats.errors.push(String(error.message || error))
      if (code && !timedOut && stderr.trim()) stats.errors.push(clip(stderr.trim(), 800))
      resolve({ ...stats, exitCode: code, timedOut, stalled, seconds: Math.round((Date.now() - started) / 100) / 10 })
    }
    child.on("error", (e) => finish(null, e))
    child.on("close", (code) => finish(code))
  })
}

function runCheck(hidden, work) {
  const r = spawnSync("bash", [path.join(hidden, "check.sh"), work], { encoding: "utf8", timeout: 180000 })
  const output = ((r.stdout || "") + (r.stderr || "")).trim()
  return { passed: r.status === 0, output: r.error ? `check could not run: ${r.error.message}` : output.slice(-1500) }
}

function diffStats(work, startSha) {
  const stat = git(work, "diff", "--shortstat", startSha).stdout || ""
  const num = (re) => Number((stat.match(re) || [])[1] || 0)
  const untracked = (git(work, "ls-files", "--others", "--exclude-standard").stdout || "").split("\n").filter(Boolean)
  const commits = Number((git(work, "rev-list", "--count", `${startSha}..HEAD`).stdout || "0").trim()) || 0
  return { files: num(/(\d+) files? changed/) + untracked.length, insertions: num(/(\d+) insertions?/),
    deletions: num(/(\d+) deletions?/), untracked: untracked.length, commits }
}

function opencodeVersion() {
  const r = spawnSync(OPENCODE, ["--version"], { encoding: "utf8", timeout: 60000, env: { ...process.env, OPENCODE_DISABLE_AUTOUPDATE: "1" } })
  return (r.stdout || "").trim() || null
}

function saveRun(run) {
  fs.mkdirSync(RUNS, { recursive: true })
  const file = path.join(RUNS, `${run.id}.json`)
  fs.writeFileSync(file + ".tmp", JSON.stringify(run, null, 2))
  fs.renameSync(file + ".tmp", file)
}

function listRuns() {
  if (!fs.existsSync(RUNS)) return []
  return fs.readdirSync(RUNS).filter((f) => f.endsWith(".json")).sort().map((f) => f.slice(0, -5))
}

function loadRun(id) {
  const runs = listRuns()
  const pick = id ? runs.find((r) => r === id || r.endsWith(id)) : runs[runs.length - 1]
  if (!pick) die(id ? `no run ${id} (see ~/.misty/evals/runs)` : "no runs yet: start one with  misty-eval run")
  return JSON.parse(fs.readFileSync(path.join(RUNS, `${pick}.json`), "utf8"))
}

function pruneOldRuns() {
  const runs = listRuns()
  for (const id of runs.slice(0, Math.max(0, runs.length - KEEP_RUNS))) {
    fs.rmSync(path.join(WORK, id), { recursive: true, force: true })
  }
}

async function cmdRun(args) {
  const all = loadTasks()
  if (!all.length) die("No tasks found. Turn on Smart Mode in Settings, or add your own with  misty-eval new ID")
  const tasks = selectTasks(all, args)
  const modes = args.mode === "both" ? ["smart", "plain"] : [args.mode || "smart"]
  if (!modes.every((m) => m === "smart" || m === "plain")) die("--mode must be smart, plain or both")
  if (modes.includes("smart") && !smartInstalled()) die("Smart Mode is not installed: turn it on in Settings > Smart Mode.")
  const repeat = Math.max(1, Number(args.repeat) || 1)

  let run
  if (args.resume) {
    run = loadRun(args.resume === true ? undefined : args.resume)
    console.log(`resuming run ${run.id}`)
  } else {
    // Milliseconds keep two quick runs apart; the format sorts by time.
    let id = new Date().toISOString().replace(/[:.]/g, "-").slice(0, 23)
    while (fs.existsSync(path.join(RUNS, `${id}.json`))) id += "x"
    run = { id, started: new Date().toISOString(), finished: null, model: args.model || null,
      variant: args.variant || null, modes, repeat, opencode: opencodeVersion(),
      tasks: tasks.map((t) => t.id), results: [] }
    saveRun(run)
  }
  pruneOldRuns()
  const total = run.tasks.length * run.modes.length * run.repeat
  let n = run.results.length
  console.log(`Misty Eval Lab · ${run.tasks.length} tasks × ${run.modes.join("+")}${run.repeat > 1 ? ` × ${run.repeat}` : ""}` +
    ` · model: ${run.model || "your default"} · results: ${path.join(RUNS, run.id + ".json")}`)

  delete run.limited
  runs: for (const taskId of run.tasks) {
    const task = all.find((t) => t.id === taskId)
    if (!task) { console.log(`skip ${taskId}: task no longer exists`); continue }
    for (const mode of run.modes) {
      for (let rep = 1; rep <= run.repeat; rep++) {
        if (run.results.some((r) => r.task === taskId && r.mode === mode && r.rep === rep)) continue
        n++
        const slot = path.join(WORK, run.id, `${taskId}-${mode}${run.repeat > 1 ? "-" + rep : ""}`)
        const work = path.join(slot, "repo")
        const hidden = path.join(slot, "hidden")
        let agent
        let startSha
        let attempts = 0
        // A provider stall (the model never answered) gets one fresh retry.
        do {
          attempts++
          fs.rmSync(slot, { recursive: true, force: true })
          writeTree(work, repoFiles(task))
          git(work, "init", "-q", "-b", "main")
          git(work, "add", "-A")
          git(work, "commit", "-q", "-m", "start")
          startSha = (git(work, "rev-parse", "HEAD").stdout || "").trim()
          process.stdout.write(`[${n}/${total}] ${pad(taskId, 26)} ${pad(mode, 5)} ${attempts > 1 ? "(retry after a stall) " : ""}… `)
          agent = await runAgent({ work, prompt: task.prompt, mode, model: run.model, variant: run.variant,
            timeout: Number(args.timeout) || task.timeout || 600, title: `misty-eval ${taskId} (${mode})`,
            eventsFile: path.join(slot, "events.jsonl") })
          if (agent.stalled) console.log(`stalled: no answer from the model in ${STALL_SECONDS}s`)
        } while (agent.stalled && attempts < 2)
        // The provider's own limit says nothing about the answer, and every
        // run after it would meet it too: stop, and let --resume finish.
        if (limited(agent)) {
          console.log("not run: the provider's usage limit is reached")
          run.limited = true
          saveRun(run)
          break runs
        }
        agent.attempts = attempts
        const diff = diffStats(work, startSha)
        // The checks only appear once the agent has finished.
        writeTree(hidden, hiddenFiles(task))
        const check = runCheck(hidden, work)
        const result = { task: taskId, category: task.category, mode, rep, passed: check.passed,
          check: check.output, ...agent, diff, lastText: clip(agent.lastText, 1500),
          slot, finished: new Date().toISOString() }
        run.results.push(result)
        saveRun(run)
        const tools = Object.values(agent.tools).reduce((a, b) => a + b, 0)
        console.log(`${check.passed ? "PASS" : "FAIL"}  ${rpad(agent.seconds + "s", 7)} ${rpad(kTokens(agent.tokens.input + agent.tokens.output), 6)} tok` +
          `  ${tools} tools${agent.stalled ? "  (model stalled)" : agent.timedOut ? "  (timed out)" : ""}${agent.errors.length ? "  error: " + clip(agent.errors[0], 120) : ""}`)
      }
    }
  }
  if (!run.limited) run.finished = new Date().toISOString()
  saveRun(run)
  console.log("")
  report(run, {})
}

// ---------------------------------------------------------------- reports
/** The provider refused to go on (free limit, quota), so nothing was tested. */
function limited(result) {
  return (result.errors || []).some((e) => /free-limit|usage limit|insufficient_quota|"status":429/i.test(e))
}

function summarize(results) {
  const s = { total: results.length, passed: 0, seconds: 0, tokens: 0, cost: 0, tools: 0, timeouts: 0, stalls: 0 }
  for (const r of results) {
    if (r.passed) s.passed++
    s.seconds += r.seconds || 0
    s.tokens += (r.tokens?.input || 0) + (r.tokens?.output || 0)
    s.cost += r.cost || 0
    s.tools += Object.values(r.tools || {}).reduce((a, b) => a + b, 0)
    if (r.timedOut) s.timeouts++
    if (r.stalled) s.stalls++
  }
  return s
}

function previousRun(run) {
  const runs = listRuns().filter((id) => id < run.id).reverse()
  for (const id of runs) {
    const other = JSON.parse(fs.readFileSync(path.join(RUNS, `${id}.json`), "utf8"))
    if ((other.model || null) === (run.model || null) && other.results.length) return other
  }
  return null
}

function report(run, args) {
  const lines = []
  const say = (s = "") => lines.push(s)
  // Runs saved before this was told apart counted these as wrong answers.
  const refused = run.results.filter(limited).length
  if (refused) run = { ...run, results: run.results.filter((r) => !limited(r)) }
  say(`Run ${run.id} · model ${run.model || "default"}${run.variant ? " · effort " + run.variant : ""}` +
    `${run.opencode ? " · OpenCode " + run.opencode : ""}${run.finished ? "" : " · UNFINISHED (resume: misty-eval run --resume)"}`)
  say("")
  say(`${pad("mode", 7)}${rpad("passed", 10)}${rpad("rate", 7)}${rpad("time", 9)}${rpad("tokens", 9)}${rpad("cost", 9)}${rpad("tools", 7)}`)
  const byMode = {}
  for (const mode of run.modes) {
    const s = summarize(run.results.filter((r) => r.mode === mode))
    byMode[mode] = s
    say(`${pad(mode, 7)}${rpad(`${s.passed}/${s.total}`, 10)}${rpad(pct(s.passed, s.total), 7)}${rpad(Math.round(s.seconds) + "s", 9)}` +
      `${rpad(kTokens(s.tokens), 9)}${rpad("$" + s.cost.toFixed(3), 9)}${rpad(s.tools, 7)}`)
  }
  if (byMode.smart && byMode.plain && byMode.smart.total && byMode.plain.total) {
    const d = Math.round(100 * (byMode.smart.passed / byMode.smart.total - byMode.plain.passed / byMode.plain.total))
    say("")
    say(`Smart Mode vs plain: ${d >= 0 ? "+" : ""}${d} points` +
      (byMode.plain.tokens ? `, ${Math.round((100 * byMode.smart.tokens) / byMode.plain.tokens)}% of the tokens` : ""))
  }
  const stalls = Object.values(byMode).reduce((a, m) => a + m.stalls, 0)
  if (stalls) say(`${stalls} run${stalls > 1 ? "s" : ""} got no answer from the model even after a retry (provider stall, not a wrong answer).`)
  if (refused || run.limited) say(`The provider's usage limit was reached: ${refused ? refused + " runs were refused and are" : "the rest is"} not counted.`)
  say("")
  say(`${pad("task", 28)}${pad("category", 14)}${run.modes.map((m) => pad(m, 8)).join("")}`)
  for (const taskId of run.tasks) {
    const rs = run.results.filter((r) => r.task === taskId)
    if (!rs.length) continue
    const cells = run.modes.map((m) => {
      const mine = rs.filter((r) => r.mode === m)
      if (!mine.length) return pad("-", 8)
      const passed = mine.filter((r) => r.passed).length
      return pad(mine.length > 1 ? `${passed}/${mine.length}` : passed ? "pass" : mine[0].stalled ? "stall" : mine[0].timedOut ? "timeout" : "FAIL", 8)
    })
    say(`${pad(taskId, 28)}${pad(rs[0].category || "", 14)}${cells.join("")}`)
  }
  const prev = previousRun(run)
  if (prev) {
    const regressions = []
    const fixes = []
    for (const r of run.results) {
      const before = prev.results.filter((p) => p.task === r.task && p.mode === r.mode)
      if (!before.length) continue
      const wasPassing = before.every((p) => p.passed)
      const wasFailing = before.every((p) => !p.passed)
      if (wasPassing && !r.passed) regressions.push(`${r.task} (${r.mode})`)
      if (wasFailing && r.passed) fixes.push(`${r.task} (${r.mode})`)
    }
    say("")
    say(`Compared with run ${prev.id}:`)
    say(regressions.length ? `  REGRESSIONS: ${[...new Set(regressions)].join(", ")}` : "  no regressions")
    if (fixes.length) say(`  newly passing: ${[...new Set(fixes)].join(", ")}`)
  }
  if (args.failures) {
    const all = loadTasks()
    for (const r of run.results.filter((x) => !x.passed)) {
      const task = all.find((t) => t.id === r.task)
      say("")
      say(`### ${r.task} (${r.mode})${r.stalled ? " — the model never answered (provider stall, retried once)" : r.timedOut ? " — timed out" : ""}`)
      if (task) say(`Task: ${clip(task.prompt, 600)}`)
      say(`Hidden check said: ${clip(r.check, 700) || "(nothing)"}`)
      say(`Agent's last words: ${clip(r.lastText, 500) || "(nothing)"}`)
      say(`Tools: ${Object.entries(r.tools || {}).map(([k, v]) => `${k}×${v}`).join(", ") || "none"} · files changed: ${r.diff?.files ?? "?"}`)
      for (const line of r.trace || []) say(`  > ${line}`)
      if (r.errors?.length) say(`Errors: ${r.errors.join(" | ")}`)
      say(`Workspace: ${path.join(r.slot || "", "repo")}`)
    }
  }
  console.log(lines.join("\n"))
}

function cmdShow(args) {
  const [runId, taskId, mode] = args._
  if (!runId || !taskId) die("usage: misty-eval show RUN TASK [smart|plain]")
  const run = loadRun(runId === "last" ? undefined : runId)
  const rs = run.results.filter((r) => r.task === taskId && (!mode || r.mode === mode))
  if (!rs.length) die(`no result for ${taskId} in run ${run.id}`)
  for (const r of rs) {
    console.log(`== ${r.task} · ${r.mode}${run.repeat > 1 ? " #" + r.rep : ""} · ${r.passed ? "PASS" : "FAIL"} · ${r.seconds}s` +
      ` · ${kTokens(r.tokens.input)} in / ${kTokens(r.tokens.output)} out · $${(r.cost || 0).toFixed(4)}`)
    console.log(`session: ${r.sessionID || "?"}   (open it: opencode -s ${r.sessionID})`)
    console.log(`tools: ${Object.entries(r.tools || {}).map(([k, v]) => `${k}×${v}`).join(", ") || "none"}` +
      ` · tool errors: ${r.toolErrors || 0} · diff: ${r.diff.files} files +${r.diff.insertions} -${r.diff.deletions}`)
    console.log(`workspace: ${path.join(r.slot, "repo")}`)
    console.log(`check output:\n${r.check || "(none)"}`)
    console.log(`agent's last message:\n${r.lastText || "(none)"}`)
    if (r.errors?.length) console.log(`errors:\n${r.errors.join("\n")}`)
    console.log("")
  }
}

// ---------------------------------------------------------------- export
function toChat(exported) {
  const messages = []
  for (const m of exported.messages || []) {
    const role = m.info?.role
    if (role === "user") {
      const text = (m.parts || []).filter((p) => p.type === "text" && !p.synthetic).map((p) => p.text).join("\n")
      if (text) messages.push({ role: "user", content: text })
    } else if (role === "assistant") {
      let current = null
      const flush = () => { if (current) messages.push(current); current = null }
      const ensure = () => (current = current || { role: "assistant", content: "" })
      const results = []
      for (const p of m.parts || []) {
        if (p.type === "step-start") { flush(); messages.push(...results.splice(0)) }
        else if (p.type === "text" && p.text) ensure().content += (current.content ? "\n" : "") + p.text
        else if (p.type === "reasoning" && p.text) ensure().reasoning = ((current.reasoning || "") + p.text).slice(0, 20000)
        else if (p.type === "tool") {
          ensure()
          current.tool_calls = current.tool_calls || []
          current.tool_calls.push({ id: p.callID, type: "function",
            function: { name: p.tool, arguments: JSON.stringify(p.state?.input ?? {}) } })
          const out = p.state?.status === "error" ? `Error: ${p.state?.error}` : p.state?.output ?? ""
          results.push({ role: "tool", tool_call_id: p.callID, content: clip(String(out), 12000) })
        }
      }
      flush()
      messages.push(...results)
    }
  }
  return messages
}

function cmdExport(args) {
  const out = args.out || path.join(BASE, `sessions-${new Date().toISOString().slice(0, 10)}.jsonl`)
  const seen = new Set()
  let written = 0
  const lines = []
  for (const id of listRuns()) {
    const run = JSON.parse(fs.readFileSync(path.join(RUNS, `${id}.json`), "utf8"))
    for (const r of run.results) {
      if ((!r.passed && !args.all) || !r.sessionID || seen.has(r.sessionID)) continue
      seen.add(r.sessionID)
      const ex = spawnSync(OPENCODE, ["export", r.sessionID], { encoding: "utf8", maxBuffer: 64 << 20, timeout: 120000,
        env: { ...process.env, OPENCODE_DISABLE_AUTOUPDATE: "1" } })
      const start = (ex.stdout || "").indexOf("{")
      if (ex.status !== 0 || start < 0) { console.error(`could not export ${r.sessionID} (${r.task})`); continue }
      let messages
      try {
        messages = toChat(JSON.parse(ex.stdout.slice(start)))
      } catch (e) {
        console.error(`could not read the export of ${r.sessionID} (${r.task}): ${e.message}`)
        continue
      }
      if (messages.length < 2) continue
      lines.push(JSON.stringify({ messages, meta: { task: r.task, category: r.category, mode: r.mode,
        passed: r.passed, model: run.model, run: run.id, tokens: r.tokens } }))
      written++
    }
  }
  fs.mkdirSync(path.dirname(out), { recursive: true })
  fs.writeFileSync(out, lines.join("\n") + (lines.length ? "\n" : ""))
  console.log(`wrote ${written} ${args.all ? "" : "passing "}sessions to ${out}`)
}

// ---------------------------------------------------------------- list/new
function cmdList() {
  const tasks = loadTasks()
  if (!tasks.length) die("No tasks found. Turn on Smart Mode in Settings, or add your own with  misty-eval new ID")
  console.log(`${pad("task", 28)}${pad("category", 14)}title`)
  for (const t of tasks) console.log(`${pad(t.id, 28)}${pad(t.category, 14)}${t.title}${t.source === "yours" ? "  (yours)" : ""}`)
  console.log(`\n${tasks.length} tasks. Your own tasks live in ${USER_TASKS}`)
}

function cmdNew(args) {
  const id = args._[0]
  if (!id || !/^[a-z0-9][a-z0-9-]*$/.test(id)) die("usage: misty-eval new ID   (lowercase letters, digits and dashes)")
  const dir = path.join(USER_TASKS, id)
  if (fs.existsSync(dir)) die(`${dir} already exists`)
  writeTree(dir, {
    "task.json": JSON.stringify({ title: "Describe the problem in a few words", category: "yours",
      prompt: "What you would ask the agent, exactly as you would type it.", timeout: 600 }, null, 2) + "\n",
    "repo/README.md": "Put the files the agent starts with in this folder.\n",
    "hidden/check.sh": `#!/usr/bin/env bash
# Runs after the agent has finished; $1 is the folder it worked in.
# Exit 0 when the work is right, anything else when it is not.
# Test behaviour, not wording: run the code, call the function, check files.
set -e
cd "$1"
test -f README.md
`,
  })
  console.log(`Created ${dir}\n  1. put the starting files in repo/\n  2. write the prompt in task.json\n  3. make hidden/check.sh test the result\n  4. try it: misty-eval run --task ${id}`)
}

// ---------------------------------------------------------------- main
const HELP = `Misty Eval Lab: does Smart Mode really make the agent better?

  misty-eval list                     the task collection
  misty-eval run [options]            run tasks; hidden checks score the work
      --mode smart|plain|both         smart = with Smart Mode (default), plain = without
      --task ID,ID  --category C      only these tasks
      --model provider/model          default: your OpenCode default model
      --variant high                  reasoning effort, if the model has it
      --repeat N                      run each task N times (models are not deterministic)
      --resume [RUN]                  finish an interrupted run
  misty-eval report [RUN] [--failures]   scores, smart vs plain, regressions
  misty-eval show RUN|last TASK [MODE]   one result in detail
  misty-eval export [--out FILE] [--all] passing sessions as JSONL (for training a model)
  misty-eval new ID                   make your own task in ~/.misty/evals/tasks

Each task calls the model for real: a run uses your tokens.`

const args = parseArgs(process.argv.slice(2))
const command = args._.shift()
switch (command) {
  case "list": cmdList(); break
  case "run": await cmdRun(args); break
  case "report": report(loadRun(args._[0]), args); break
  case "show": cmdShow(args); break
  case "export": cmdExport(args); break
  case "new": cmdNew(args); break
  case undefined: case "help": case "-h": case "--help": console.log(HELP); break
  default: die(`unknown command: ${command}\n\n${HELP}`)
}
