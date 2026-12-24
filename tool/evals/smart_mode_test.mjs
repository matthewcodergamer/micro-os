#!/usr/bin/env node
// CI tests for Smart Mode's Node parts: the plugin's skill routing and memory
// block, the misty MCP server (remember/recall/task/map), and the misty-eval
// runner end to end with a fake `opencode` binary (no model, no network).
//
//   node tool/evals/smart_mode_test.mjs
import assert from "node:assert/strict"
import { spawn, spawnSync } from "node:child_process"
import fs from "node:fs"
import os from "node:os"
import path from "node:path"
import { fileURLToPath } from "node:url"

const REPO = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..", "..")
const PACK = path.join(REPO, "assets", "opencode-pack")
const TMP = fs.mkdtempSync(path.join(os.tmpdir(), "misty-smart-test-"))
const HOME = path.join(TMP, "home")
const CONFIG = path.join(HOME, ".config", "opencode")
fs.mkdirSync(CONFIG, { recursive: true })
process.env.HOME = HOME
delete process.env.XDG_CONFIG_HOME

let failures = 0
async function test(name, fn) {
  try {
    await fn()
    console.log(`ok   ${name}`)
  } catch (e) {
    failures++
    console.log(`FAIL ${name}\n     ${String(e.stack || e).split("\n").slice(0, 6).join("\n     ")}`)
  }
}

// ------------------------------------------------------------------ plugin
for (const skill of fs.readdirSync(path.join(PACK, "skills"))) {
  fs.mkdirSync(path.join(CONFIG, "skills", skill), { recursive: true })
  fs.copyFileSync(path.join(PACK, "skills", skill, "SKILL.md"), path.join(CONFIG, "skills", skill, "SKILL.md"))
}
const project = path.join(TMP, "project")
fs.mkdirSync(path.join(project, ".git"), { recursive: true })
// OpenCode V2 loads the default export and calls setup(ctx); the plugin
// registers its hooks on the context it is given. Keep the callbacks so a
// test can drive a prompt and read what the next request would carry.
const plugin = (await import(path.join(PACK, "plugins", "misty-smart-mode.js"))).default
assert.equal(plugin.id, "misty.smart-mode")
const hooks = { session: {}, tool: {} }
const synthetic = []
const modelList = [{ providerID: "p", id: "thinker", variants: { low: {}, high: {}, max: {} } }, { providerID: "p", id: "plain" }]
await plugin.setup({
  location: { directory: project, worktree: project },
  session: {
    hook: async (name, callback) => { hooks.session[name] = callback },
    synthetic: async (message) => { synthetic.push(message) },
  },
  tool: { hook: async (name, callback) => { hooks.tool[name] = callback } },
  model: { list: async () => modelList },
  event: { subscribe: async function* () {} },
})

async function noteFor(sessionID, text, files = []) {
  await hooks.session.prompt({ sessionID, prompt: { text, files } })
  const out = { system: [] }
  await hooks.session.context({ sessionID, system: out.system })
  return out.system.map((part) => part.text ?? String(part)).join("\n")
}

await test("plugin routes a slow, broken app to performance + debugging", async () => {
  const note = await noteFor("a", "OpenCode is slow and just shows a white box")
  assert.match(note, /misty-performance/)
  assert.match(note, /misty-debugging/)
  assert.doesNotMatch(note, /misty-security/)
})

await test("plugin routes attached reference images to misty-reference-match", async () => {
  const note = await noteFor("b", "Make Settings look like this",
    [{ mime: "image/png", uri: "file:///tmp/ref.png" }])
  assert.match(note, /misty-reference-match/)
  assert.match(note, /attached 1 image/)
})

await test("plugin routes reading text from a picture to misty-ocr", async () => {
  const note = await noteFor("ocr", "extract the text from this screenshot")
  assert.match(note, /misty-ocr/)
})

await test("plugin suggests nothing for small talk and caps suggestions at five", async () => {
  assert.equal(await noteFor("c", "hello there"), "")
  const busy = await noteFor("d", "the slow login page crashes, the flutter widget test fails, research the best library and refactor the architecture")
  const skills = (busy.split("When the work is done")[0].match(/^- misty-/gm) || []).length
  assert.ok(skills <= 5, busy)
})

await test("one weak word does not drag a skill in", async () => {
  const note = await noteFor("w", "what is the current date")
  assert.doesNotMatch(note, /misty-research/)
  assert.doesNotMatch(note, /misty-ui-polish/)
})

await test("skills bring the skills they depend on; reviewers only when a review is asked for", async () => {
  const note = await noteFor("dep", "Make the settings page look like this reference", [{ mime: "image/png", uri: "file:///tmp/r.png" }])
  assert.match(note, /misty-reference-match/)
  assert.match(note, /misty-screenshots: needed by/)
  assert.doesNotMatch(note, /misty-visual-qa/, "no subagent nobody asked for")
  const sec = await noteFor("sec", "audit the login for a path traversal vulnerability")
  assert.match(sec, /misty-security/)
  assert.match(sec, /misty-auditor/)
  const fix = await noteFor("fx", "fix the path traversal vulnerability in the file server")
  assert.match(fix, /misty-security/)
  assert.doesNotMatch(fix, /misty-auditor/)
})

const LONG = [
  "Add a dark mode toggle to settings and persist it.",
  "Then fix the crash when the notes list is empty.",
  "Also make the search faster, it lags on big folders.",
  "Write tests for the new toggle and update the README.",
  "Finally rename the Files app to Finder everywhere.",
].join(" ")

await test("a complex request gets the work protocol and misty-think, with a self-review instead of a subagent", async () => {
  const note = await noteFor("cx", LONG)
  assert.match(note, /This is a complex request/)
  assert.match(note, /misty-think/)
  assert.match(note, /self-review/)
  assert.doesNotMatch(note, /- misty-reviewer:/)
  const asked = await noteFor("cy", LONG + " Then get a second opinion on the diff.")
  assert.match(asked, /misty-reviewer/)
  const simple = await noteFor("sx", "fix the typo in the README title")
  assert.doesNotMatch(simple, /complex request/)
})

await test("after edits on a multi-ask request the agent is asked to prove each ask, once", async () => {
  synthetic.length = 0
  await noteFor("loop", LONG)
  await hooks.session["experimental.idle"]({ sessionID: "loop", background: [] })
  assert.equal(synthetic.length, 0, "no self-check without edits")
  await hooks.tool["execute.after"]({ tool: "edit", sessionID: "loop", status: "completed", result: { output: "ok" } })
  await hooks.session["experimental.idle"]({ sessionID: "loop", background: [] })
  assert.equal(synthetic.length, 1)
  assert.match(synthetic[0].text, /Misty self-check/)
  await hooks.session["experimental.idle"]({ sessionID: "loop", background: [] })
  assert.equal(synthetic.length, 1, "bounded to one extra turn")
  // The synthetic message itself must not start a new request.
  await hooks.session.prompt({ sessionID: "loop", prompt: { text: synthetic[0].text, files: [] } })
  await hooks.session["experimental.idle"]({ sessionID: "loop", background: [] })
  assert.equal(synthetic.length, 1)
  // A simple one-ask request is left alone.
  await noteFor("one", "fix the typo in the README title")
  await hooks.tool["execute.after"]({ tool: "edit", sessionID: "one", status: "completed", result: {} })
  await hooks.session["experimental.idle"]({ sessionID: "one", background: [] })
  assert.equal(synthetic.length, 1)
  // A single bug fix is compared with the old code, once.
  await noteFor("fix", "Searching for cafe crashes when a note has no body. Fix search in notes.py.")
  await hooks.tool["execute.after"]({ tool: "edit", sessionID: "fix", status: "completed", result: {} })
  for (let i = 0; i < 2; i++) await hooks.session["experimental.idle"]({ sessionID: "fix", background: [] })
  assert.equal(synthetic.length, 2)
  assert.match(synthetic[1].text, /Misty self-check.*\n.*git show HEAD:FILE/)
  assert.doesNotMatch(synthetic[1].text, /List every ask/)
})

await test("OpenCode 2.x: thinking level follows the request through model.resolve", async () => {
  const level = async (id, text, model = { providerID: "p", id: "thinker" }, kind = "primary") => {
    await hooks.session.prompt({ sessionID: id, prompt: { text, files: [] } })
    const event = { sessionID: id, agent: "build", kind, model }
    await hooks.session["experimental.model.resolve"](event)
    return event.model.variant
  }
  assert.equal(await level("m1", LONG), "max")
  assert.equal(await level("m2", "Fix the crash in parser.js when the file is empty"), "high")
  assert.equal(await level("m3", "thanks, looks good"), undefined)
  assert.equal(await level("m4", LONG, { providerID: "p", id: "plain" }), undefined, "a model without levels")
  assert.equal(await level("m5", LONG, { providerID: "p", id: "thinker", variant: "low" }), "low", "the user chose")
  assert.equal(await level("m6", LONG, undefined, "title"), undefined, "titles do not need thinking")
})

await test("OpenCode 1.x: thinking level follows the request, never over the user's own", async () => {
  const v1 = await plugin.server({ directory: project, worktree: project, client: { session: { prompt: async () => {} } } })
  const variants = { low: { reasoningEffort: "low" }, high: { reasoningEffort: "high" }, max: { reasoningEffort: "max" } }
  const level = async (id, text, { agent = "build", message = {}, model = { variants } } = {}) => {
    await v1["chat.message"]({ sessionID: id }, { parts: [{ type: "text", text }] })
    const out = { options: { keep: 1 } }
    await v1["chat.params"]({ sessionID: id, agent, model, message }, out)
    assert.equal(out.options.keep, 1)
    return out.options.reasoningEffort
  }
  assert.equal(await level("e1", LONG), "max")
  assert.equal(await level("e2", "Fix the crash in parser.js when the file is empty"), "high")
  assert.equal(await level("e3", "thanks, looks good"), undefined)
  assert.equal(await level("e4", LONG, { agent: "title" }), undefined, "titles do not need thinking")
  assert.equal(await level("e5", LONG, { message: { model: { variant: "low" } } }), undefined, "the user chose")
  assert.equal(await level("e6", LONG, { model: { variants: {} } }), undefined, "a model without levels")
  assert.equal(await level("e7", LONG, { model: { variants: { high: { reasoningEffort: "high" } } } }), "high")
})

const edit = (sessionID, path) =>
  hooks.tool["execute.after"]({ tool: "edit", sessionID, status: "completed", input: { filePath: path }, result: {} })
const shell = (sessionID, command, exit = 0, output = "") =>
  hooks.tool["execute.after"]({ tool: "shell", sessionID, status: "completed", input: { command }, result: { output: { exitCode: exit, output }, metadata: { exit } } })
const idle = (sessionID) => hooks.session["experimental.idle"]({ sessionID, background: [] })

const SPEC = "Implement runJobs(jobs, limit) in lib/jobs.js. A job starts when everything it needs has succeeded. A job that fails does not stop the others. " +
  "The promise resolves to one entry per id in the order of the list. Reject with an Error that names the ids for a duplicate id or a cycle."

await test("something built to a list of rules is tested rule by rule, also when the rules speak of failures", async () => {
  synthetic.length = 0
  await noteFor("spec", SPEC)
  await edit("spec", "lib/jobs.js")
  await idle("spec")
  assert.equal(synthetic.length, 1)
  assert.match(synthetic[0].text, /sentence by sentence/)
  assert.doesNotMatch(synthetic[0].text, /git show HEAD:FILE/)
  synthetic.length = 0
  await noteFor("slow", "The report takes minutes on real data. Make it faster.")
  await noteFor("slow", "Speed up report() in report.py, it is too slow.")
  await edit("slow", "report.py")
  await idle("slow")
  assert.match(synthetic[0].text, /few thousand random inputs/)
})

await test("what was changed decides the check when the words do not: old code is compared, new code is tested by its rules", async () => {
  const git = (...args) => spawnSync("git", ["-C", project, "-c", "user.name=t", "-c", "user.email=t@t", ...args], { encoding: "utf8" })
  fs.rmSync(path.join(project, ".git"), { recursive: true, force: true })
  git("init", "-q")
  fs.writeFileSync(path.join(project, "old.py"), Array.from({ length: 12 }, (_, i) => `a${i} = ${i}`).join("\n"))
  fs.writeFileSync(path.join(project, "stub.py"), "def f(x):\n    raise NotImplementedError\n")
  git("add", "-A"); git("commit", "-qm", "start")
  const words = "Searching the notes should also find words when I type them with an accent, like cafe and café, because customers type both of them."
  for (const [file, expected] of [["old.py", /git show HEAD:FILE/], ["stub.py", /sentence by sentence/], ["fresh.py", /sentence by sentence/]]) {
    synthetic.length = 0
    await noteFor("w" + file, words)
    await edit("w" + file, path.join(project, file))
    await idle("w" + file)
    assert.match(synthetic[0].text, expected, file)
  }
  for (const f of ["old.py", "stub.py"]) fs.rmSync(path.join(project, f))
})

await test("the test gate: broken files and tests that were not run, or failed, go back; twice at most", async () => {
  const pack = path.join(project, "package.json")
  const file = path.join(project, "gate.js")
  fs.writeFileSync(file, "export const a = 1\n")
  const ask = async (id) => { synthetic.length = 0; await noteFor(id, "rename the variable in gate.js") }
  // No tests in the project: nothing to insist on.
  await ask("g0"); await edit("g0", file); await idle("g0")
  assert.equal(synthetic.length, 0)
  fs.writeFileSync(pack, JSON.stringify({ scripts: { test: "node --test" } }))
  try {
    await ask("g1"); await edit("g1", file); await shell("g1", "npm test 2>&1 | tail -5", 0, "# pass 4\n# fail 0"); await idle("g1")
    assert.equal(synthetic.length, 0, "passing tests after the last edit are enough")
    await edit("g1", file); await idle("g1")
    assert.match(synthetic[0].text, /changed files after your last test run\. Run `npm test`/)
    await shell("g1", "npm test | tail -5", 0, "# pass 3\n# fail 1"); await idle("g1")
    assert.match(synthetic[1].text, /last test run failed/, "a pipe hides the exit code, not the output")
    await idle("g1")
    assert.equal(synthetic.length, 2, "never more than two rounds")
    await ask("g2"); await edit("g2", file); await idle("g2")
    assert.match(synthetic[0].text, /never ran the project's tests/)
    fs.writeFileSync(file, "export const a = (\n")
    await ask("g3"); await edit("g3", file); await shell("g3", "npm test"); await idle("g3")
    assert.match(synthetic[0].text, /does not parse any more/)
  } finally {
    fs.rmSync(pack); fs.rmSync(file)
  }
})

await test("with Bun at hand it checks TypeScript and JSX too, without starting a program", async () => {
  const file = path.join(project, "view.tsx")
  fs.writeFileSync(file, "const a = <b>")
  const seen = []
  globalThis.Bun = { Transpiler: class {
    constructor({ loader }) { this.loader = loader }
    transformSync(code) { seen.push(this.loader); if (code.includes("<b>")) throw { errors: [{ message: "Unexpected end of file", position: { line: 1 } }] } }
  } }
  try {
    synthetic.length = 0
    await noteFor("b1", "rename it in view.tsx"); await edit("b1", file); await idle("b1")
    assert.match(synthetic[0].text, /does not parse any more:\n.*view\.tsx: Unexpected end of file \(line 1\)/)
    assert.deepEqual(seen, ["tsx"])
  } finally {
    delete globalThis.Bun
    fs.rmSync(file)
  }
})

await test("the browser edition gets rules and skills that name nothing it lacks", async () => {
  const out = path.join(project, "browser-pack")
  const made = spawnSync("python3", [path.join(PACK, "../../tool/browser-linux/smart_mode.py"), out], { encoding: "utf8" })
  assert.equal(made.status, 0, made.stderr)
  const config = path.join(out, "root/.config/opencode")
  assert.match(fs.readFileSync(path.join(config, "AGENTS.md"), "utf8"), /emulated Alpine Linux[\s\S]*### Prove each step[\s\S]*\.misty\/notes\.md/)
  // The plugin there: no misty_* tools to point at, and a reminder how slow it is.
  const script = `
    const plugin = (await import(${JSON.stringify(path.join(config, "plugins/misty-smart-mode.js"))})).default
    const hooks = {}, said = []
    await plugin.setup({ location: { directory: ${JSON.stringify(project)} }, session: { hook: async (n, f) => { hooks[n] = f }, synthetic: async (m) => said.push(m.text) },
      tool: { hook: async (n, f) => { hooks[n] = f } }, event: { subscribe: async function* () {} }, model: { list: async () => [] } })
    await hooks.prompt({ sessionID: "s", prompt: { text: "Like last time: fix the crash in a.py, then add a test, then update the docs, then rename calc to total, and also make it faster." } })
    const event = { sessionID: "s", system: [], messages: [] }
    await hooks.context(event)
    await hooks["execute.after"]({ sessionID: "s", tool: "edit", input: { filePath: "none.py" }, status: "completed", result: {} })
    await hooks["experimental.idle"]({ sessionID: "s" })
    console.log(JSON.stringify({ system: event.system.map((x) => x.text).join("\\n"), said: said.join("\\n") }))`
  const ran = spawnSync("node", ["--input-type=module", "-e", script], { encoding: "utf8", env: { ...process.env, HOME: path.join(out, "root"), MISTY_SLOW_COMPUTER: "1" } })
  assert.equal(ran.status, 0, ran.stderr)
  const { system, said } = JSON.parse(ran.stdout)
  assert.match(system, /misty-debugging/)
  assert.match(system, /search \.misty\/history with rg/)
  assert.doesNotMatch(system + said, /misty_\w/)
  assert.match(said, /This computer is emulated/)
  fs.rmSync(out, { recursive: true })
})

await test("a reply lost to thinking makes the model write first and think less, for that request only", async () => {
  const model = { providerID: "p", id: "thinker" }
  const level = async (variant) => {
    const event = { sessionID: "cut", kind: "primary", model: { ...model, variant } }
    await hooks.session["experimental.model.resolve"](event)
    return event.model.variant
  }
  const system = async (last) => {
    const out = { sessionID: "cut", system: [], messages: [{ role: "user", content: last }] }
    await hooks.session.context(out)
    return out.system.map((part) => part.text).join("\n")
  }
  synthetic.length = 0
  await noteFor("cut", LONG)
  assert.equal(await level("default"), "max")
  assert.doesNotMatch(await system(LONG), /misty-cut-off/)
  assert.match(await system("Your last response hit the output token limit (stop reason: length)."), /Write the file now/)
  assert.equal(await level("max"), "low")
  // The check at the end thinks properly again.
  await hooks.tool["execute.after"]({ tool: "write", sessionID: "cut", status: "completed", result: {} })
  await hooks.session["experimental.idle"]({ sessionID: "cut", background: [] })
  assert.equal(synthetic.length, 1)
  assert.equal(await level("low"), "max")
  assert.doesNotMatch(await system("[Misty self-check]"), /misty-cut-off/)
  // A level the user picked is never touched.
  await noteFor("cut", LONG)
  assert.equal(await level("high"), "high")
})

await test("OpenCode 1.x: default.server() gives the same routing and the self-check", async () => {
  assert.equal(typeof plugin.server, "function", "1.19 needs default.server()")
  const prompts = []
  const v1 = await plugin.server({ directory: project, worktree: project,
    client: { session: { prompt: async (x) => { prompts.push(x); return {} } } } })
  const sid = "v1"
  await v1["chat.message"]({ sessionID: sid }, { message: {}, parts: [{ type: "text", text: LONG }] })
  const out = { system: [] }
  await v1["experimental.chat.system.transform"]({ sessionID: sid }, out)
  assert.match(out.system.join("\n"), /complex request/)
  await v1["tool.execute.after"]({ tool: "edit", sessionID: sid, callID: "c1" }, { output: "ok" })
  await v1.event({ event: { type: "session.idle", properties: { sessionID: sid } } })
  await v1.event({ event: { type: "session.idle", properties: { sessionID: sid } } })
  assert.equal(prompts.length, 1)
  assert.equal(prompts[0].path.id, sid)
  assert.match(prompts[0].body.parts[0].text, /Misty self-check/)
})

await test("plugin puts project notes and the open task into each request", async () => {
  fs.mkdirSync(path.join(project, ".misty"), { recursive: true })
  fs.writeFileSync(path.join(project, ".misty", "notes.md"), "## Commands that work\n- 2026-11-30: build with make fast\n")
  fs.writeFileSync(path.join(project, ".misty", "task.md"), "# Task: ship it\n- [x] one\n- [ ] two\n")
  const note = await noteFor("e", "continue")
  assert.match(note, /Misty memory from earlier sessions/)
  assert.match(note, /build with make fast/)
  assert.match(note, /Unfinished task/)
  const history = fs.readdirSync(path.join(project, ".misty", "history"))
  assert.equal(history.length, 1)
})

// ------------------------------------------------------------------ MCP
function mcp(requests) {
  return new Promise((resolve, reject) => {
    const child = spawn("node", [path.join(PACK, "mcp", "misty-mind.mjs")], { cwd: project, env: { ...process.env, HOME } })
    let out = ""
    const replies = new Map()
    child.stdout.on("data", (chunk) => {
      out += chunk
      let nl
      while ((nl = out.indexOf("\n")) >= 0) {
        const line = out.slice(0, nl)
        out = out.slice(nl + 1)
        if (!line.trim()) continue
        const msg = JSON.parse(line)
        replies.set(msg.id, msg)
        if (replies.size === requests.length) { child.kill(); resolve(replies) }
      }
    })
    child.on("error", reject)
    setTimeout(() => { child.kill(); reject(new Error(`timeout; got ${replies.size}/${requests.length}`)) }, 20000)
    for (const r of requests) child.stdin.write(JSON.stringify({ jsonrpc: "2.0", ...r }) + "\n")
  })
}
const call = (id, name, args) => ({ id, method: "tools/call", params: { name, arguments: { directory: project, ...args } } })
const text = (reply) => reply.result.content.map((c) => c.text).join("\n")

await test("misty MCP server lists its five tools", async () => {
  const r = await mcp([{ id: 1, method: "initialize", params: { protocolVersion: "2024-11-05", capabilities: {}, clientInfo: { name: "t", version: "1" } } },
    { id: 2, method: "tools/list" }])
  assert.equal(r.get(1).result.serverInfo.name, "misty")
  assert.deepEqual(r.get(2).result.tools.map((t) => t.name).sort(), ["map", "recall", "remember", "task", "think"])
})

await test("remember then recall finds the saved bug cause", async () => {
  const r = await mcp([call(1, "remember", { text: "Terminal scroll failed because xterm reports global wheel coordinates", kind: "bug" }),
    call(2, "recall", { query: "terminal scroll wheel" })])
  assert.ok(!r.get(1).result.isError, text(r.get(1)))
  assert.match(text(r.get(2)), /global wheel coordinates/)
  assert.match(fs.readFileSync(path.join(project, ".misty", "notes.md"), "utf8"), /## Bugs/)
})

await test("task tool keeps a plan on disk", async () => {
  const r = await mcp([call(1, "task", { action: "set", goal: "Ship v2", steps: ["build", "test"] }),
    call(2, "task", { action: "update", step: 1, status: "done" }), call(3, "task", { action: "get" })])
  assert.match(text(r.get(3)), /Ship v2/)
  assert.match(fs.readFileSync(path.join(project, ".misty", "task.md"), "utf8"), /- \[x\] build/)
})

await test("map finds where a function is defined", async () => {
  fs.mkdirSync(path.join(project, "lib"), { recursive: true })
  fs.writeFileSync(path.join(project, "lib", "display.dart"), "class Runtime {\n  Future<void> ensureDisplay() async {}\n}\n")
  const r = await mcp([call(1, "map", { query: "ensureDisplay", refresh: true })])
  assert.match(text(r.get(1)), /lib\/display\.dart:2/)
})

// ------------------------------------------------------------------ eval runner
const bin = path.join(TMP, "bin")
fs.mkdirSync(bin)
const fakeLog = path.join(TMP, "fake-opencode.jsonl")
const solution = path.join(REPO, "tool", "evals", "tasks", "debug-pagination", "solution", "src", "paginate.js")
fs.writeFileSync(path.join(bin, "opencode"), `#!/usr/bin/env node
// Stands in for "opencode run --format json": fixes the pagination task by
// copying the reference solution, and does nothing useful for other tasks.
const fs = require("fs"), path = require("path")
const args = process.argv.slice(2)
if (args[0] === "--version") { console.log("0.0.0-fake"); process.exit(0) }
if (args[0] === "export") { console.log("not a real session"); process.exit(0) }
const dir = args[args.indexOf("--dir") + 1]
let prompt = ""
process.stdin.on("data", (c) => (prompt += c))
process.stdin.on("end", () => {
  fs.appendFileSync(${JSON.stringify(fakeLog)}, JSON.stringify({ args, prompt, xdg: process.env.XDG_CONFIG_HOME || null,
    config: process.env.OPENCODE_CONFIG || null }) + "\\n")
  const ev = (type, part) => console.log(JSON.stringify({ type, sessionID: "ses_fake", part: { sessionID: "ses_fake", ...part } }))
  ev("step_start", { type: "step-start" })
  if (process.env.FAKE_LIMIT) {
    console.log(JSON.stringify({ type: "error", sessionID: "ses_fake", error: { type: "provider.free-limit", message: "Free usage limit reached.", status: 429 } }))
    return
  }
  if (/page 2/.test(prompt) && !process.env.FAKE_BREAK) {
    fs.copyFileSync(${JSON.stringify(solution)}, path.join(dir, "src", "paginate.js"))
    ev("tool_use", { type: "tool", tool: "edit", state: { status: "completed" } })
  }
  ev("text", { type: "text", text: "Done." })
  ev("step_finish", { type: "step-finish", tokens: { input: 1200, output: 300, reasoning: 0, cache: { read: 100, write: 0 } }, cost: 0.002 })
})
`)
fs.chmodSync(path.join(bin, "opencode"), 0o755)
fs.writeFileSync(path.join(CONFIG, "misty-smart-mode.json"), "{}\n")
fs.writeFileSync(path.join(CONFIG, "opencode.json"), '{"model":"mock/model"}\n')

function evalCli(args, extraEnv = {}) {
  return spawnSync("node", [path.join(PACK, "evals", "misty-eval.mjs"), ...args], { encoding: "utf8", timeout: 180000,
    env: { ...process.env, HOME, MISTY_OPENCODE: path.join(bin, "opencode"), OPENCODE_CONFIG: "", ...extraEnv } })
}
const runs = path.join(HOME, ".misty", "evals", "runs")
const lastRun = () => JSON.parse(fs.readFileSync(path.join(runs, fs.readdirSync(runs).sort().at(-1)), "utf8"))

await test("misty-eval run scores tasks with the hidden checks in both modes", async () => {
  const r = evalCli(["run", "--task", "debug-pagination,debug-shared-tags", "--mode", "both"])
  assert.equal(r.status, 0, r.stdout + r.stderr)
  const run = lastRun()
  const by = Object.fromEntries(run.results.map((x) => [`${x.task}/${x.mode}`, x]))
  assert.equal(by["debug-pagination/smart"].passed, true, by["debug-pagination/smart"].check)
  assert.equal(by["debug-pagination/plain"].passed, true)
  assert.equal(by["debug-shared-tags/smart"].passed, false)
  assert.equal(by["debug-pagination/smart"].tokens.input, 1200)
  assert.equal(by["debug-pagination/smart"].tools.edit, 1)
  assert.equal(by["debug-pagination/smart"].sessionID, "ses_fake")
  assert.ok(by["debug-pagination/smart"].diff.files >= 1)
  assert.match(r.stdout, /smart\s+1\/2\s+50%/)
})

await test("plain mode hides Smart Mode; smart mode loads it; prompts arrive intact", async () => {
  const calls = fs.readFileSync(fakeLog, "utf8").trim().split("\n").map((l) => JSON.parse(l))
  const plain = calls.filter((c) => c.args.join(" ").includes("(plain)"))
  const smart = calls.filter((c) => c.args.join(" ").includes("(smart)"))
  assert.ok(plain.length && smart.length)
  for (const c of plain) {
    assert.equal(c.config, null)
    assert.ok(c.xdg && fs.existsSync(path.join(c.xdg, "opencode", "opencode.json")))
    assert.ok(!fs.existsSync(path.join(c.xdg, "opencode", "skills")))
  }
  for (const c of smart) assert.equal(c.config, path.join(CONFIG, "misty-smart-mode.json"))
  assert.ok(calls.every((c) => !c.args.some((a) => a.includes("Customers report"))), "prompt must go on stdin")
  assert.match(calls[0].prompt, /page 2 starts with the last item/)
})

await test("a later run that breaks a passing task is reported as a regression", async () => {
  const r = evalCli(["run", "--task", "debug-pagination", "--mode", "smart"], { FAKE_BREAK: "1" })
  assert.equal(r.status, 0, r.stderr)
  assert.match(r.stdout, /REGRESSIONS: debug-pagination \(smart\)/)
  const report = evalCli(["report", "--failures"])
  assert.match(report.stdout, /### debug-pagination \(smart\)/)
  assert.match(report.stdout, /Hidden check said/)
})

await test("a run the provider refuses is not a wrong answer: it stops and can be resumed", async () => {
  const r = evalCli(["run", "--task", "debug-pagination,debug-shared-tags", "--mode", "smart"], { FAKE_LIMIT: "1" })
  assert.equal(r.status, 0, r.stderr)
  assert.match(r.stdout, /usage limit was reached: the rest is not counted/)
  assert.equal(lastRun().results.length, 0)
  assert.equal(lastRun().finished, null)
  const again = evalCli(["run", "--resume"])
  assert.equal(again.status, 0, again.stdout + again.stderr)
  assert.match(again.stdout, /smart\s+1\/2/)
  assert.ok(lastRun().finished)
})

await test("hidden checks are not readable as plain text in the shipped suite", async () => {
  const suite = fs.readFileSync(path.join(PACK, "evals", "suite.json"), "utf8")
  assert.doesNotMatch(suite, /assert\.deepEqual\(paginate/)
  assert.doesNotMatch(suite, /Math\.ceil/)
  assert.equal(JSON.parse(suite).tasks.length, fs.readdirSync(path.join(REPO, "tool", "evals", "tasks")).length)
})

await test("misty-eval new scaffolds a task that list shows", async () => {
  assert.equal(evalCli(["new", "my-bug"]).status, 0)
  assert.match(evalCli(["list"]).stdout, /my-bug .*\(yours\)/)
})

await test("export writes passing sessions as JSONL", async () => {
  // The fake binary cannot export, so nothing is written, but it must not crash.
  const out = path.join(TMP, "export.jsonl")
  const r = evalCli(["export", "--out", out])
  assert.equal(r.status, 0, r.stderr)
  assert.ok(fs.existsSync(out))
})

fs.rmSync(TMP, { recursive: true, force: true })
console.log(failures ? `${failures} failed` : "all passed")
process.exit(failures ? 1 : 0)
