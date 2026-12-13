#!/usr/bin/env node
// Measures whether real coding agents can run in the browser-local x86-64
// Linux (v86_64 + Alpine). Boots Alpine over the serial console, brings up
// networking through a Wisp proxy, installs the official OpenCode and Claude
// Code Linux builds inside the guest and times them.
//
//   node tool/browser-linux/probe.mjs --iso alpine.iso --kernel vmlinuz-virt \
//     --initrd initramfs-virt --wisp wisp://127.0.0.1:8000/wisp/ [--mem 1024] [--out probe.json]
//
// Runs on Node's WebAssembly engine, so the timings are desktop-browser
// timings; an iPhone is slower. CI evidence, not a phone measurement.

import fs from "node:fs"
import path from "node:path"
import url from "node:url"
import { execSync } from "node:child_process"

const here = path.dirname(url.fileURLToPath(import.meta.url))
const v86dir = path.resolve(here, "../../third_party/v86_64")

const args = process.argv.slice(2)
const arg = (name, def) => { const i = args.indexOf(name); return i >= 0 ? args[i + 1] : def }
const ISO = arg("--iso")
const KERNEL = arg("--kernel")
const INITRD = arg("--initrd")
const WISP = arg("--wisp", "")
const MEM = Number(arg("--mem", 1024))
const OUT = arg("--out", "probe.json")
const MODEL = arg("--model", "opencode/deepseek-v4.1-flash-free")
// --browser webkit runs the VM inside WebKit (Safari's engine) instead of
// Node; --site is the URL where probe.html, build/, bios/ and the Alpine
// files are served.
const BROWSER = arg("--browser", "")
const SITE = arg("--site", "http://127.0.0.1:8000/")
// --boot-only stops at the root shell; --no-jit runs the emulator's
// interpreter only (to tell a JIT problem from a memory problem).
const BOOT_ONLY = args.includes("--boot-only")
const NO_JIT = args.includes("--no-jit")

const report = { engine: BROWSER || "node", jit: !NO_JIT, memoryMb: MEM, wisp: WISP, steps: [], started: new Date().toISOString() }
const save = () => fs.writeFileSync(OUT, JSON.stringify(report, null, 2))
const t0 = Date.now()
const secs = (from) => Math.round((Date.now() - from) / 100) / 10

// The WebKit content processes' resident memory, in MB (Linux CI only).
function webkitRssMb() {
  try {
    let kb = 0
    for (const line of execSync("ps -eo rss,comm", { encoding: "utf8" }).split("\n")) {
      const [rss, ...rest] = line.trim().split(/\s+/)
      if (/WebKitWebProces|WebProcess/.test(rest.join(" "))) kb += Number(rss) || 0
    }
    return Math.round(kb / 1024)
  } catch { return null }
}

let out = ""
const onText = (t) => {
  out += t
  if (out.length > 400000) out = out.slice(-200000)
}
let send
let destroy
let browser
if (BROWSER === "webkit") {
  const { webkit } = await import("playwright")
  browser = await webkit.launch()
  const page = await (await browser.newContext()).newPage()
  page.on("pageerror", (e) => console.log("page error:", String(e).slice(0, 300)))
  page.on("crash", () => { report.error = "WebKit page crashed"; console.log("WebKit page crashed"); save() })
  await page.exposeFunction("__serial", (t) => onText(t))
  await page.goto(SITE + "probe.html")
  page.on("console", (m) => { if (/error|fail|abort|unimplemented/i.test(m.text())) console.log("console:", m.text().slice(0, 300)) })
  await page.evaluate(({ mem, wisp, noJit }) => window.startVM(mem, wisp, noJit), { mem: MEM, wisp: WISP, noJit: NO_JIT })
  send = (s) => page.evaluate((s) => window.vm.serial0_send(s), s).catch(() => {})
  destroy = () => browser.close()
  report.sample = () => webkitRssMb()
} else {
  const { V86 } = await import(path.join(v86dir, "build/libv86.mjs"))
  const emulator = new V86({
    wasm_path: path.join(v86dir, "build/v86.wasm"),
    bios: { url: path.join(v86dir, "bios/seabios.bin") },
    vga_bios: { url: path.join(v86dir, "bios/vgabios.bin") },
    cdrom: { url: ISO },
    bzimage: { url: KERNEL },
    initrd: { url: INITRD },
    cmdline: "modules=loop,squashfs,sd-mod,usb-storage console=ttyS0 quiet",
    memory_size: MEM * 1024 * 1024,
    net_device: WISP ? { type: "virtio", relay_url: WISP } : undefined,
    autostart: true,
    log_level: 0,
    disable_jit: NO_JIT,
  })
  emulator.add_listener("serial0-output-byte", (b) => onText(String.fromCharCode(b)))
  send = (s) => emulator.serial0_send(s)
  destroy = () => emulator.destroy()
}

async function waitFor(re, ms, from = 0) {
  const end = Date.now() + ms
  for (;;) {
    const m = out.slice(from).match(re)
    if (m) return m
    if (Date.now() > end) throw new Error(`timed out waiting for ${re} (last output: ${JSON.stringify(out.slice(-600))})`)
    await new Promise((r) => setTimeout(r, 200))
  }
}

let seq = 0
// Runs a shell command in the guest; returns { code, output, seconds }.
async function sh(cmd, ms) {
  const tag = `__MISTY_${++seq}__`
  const from = out.length
  const started = Date.now()
  send(`${cmd}; echo ${tag}$?\n`)
  const m = await waitFor(new RegExp(`${tag}(\\d+)`), ms, from)
  const text = out.slice(from, from + m.index).replace(/\r/g, "")
  const lines = text.split("\n").filter((l) => !l.includes("__MISTY_")) // the echoed command, if any
  return { code: Number(m[1]), output: lines.join("\n").trim().slice(-3000), seconds: secs(started) }
}

async function step(name, cmd, ms) {
  process.stdout.write(`[${secs(t0)}s] ${name} … `)
  let r
  try { r = await sh(cmd, ms) } catch (e) { r = { code: -1, output: String(e.message).slice(-1500), seconds: null, timedOut: true } }
  if (report.sample) r.webkitRssMb = report.sample()
  report.steps.push({ name, cmd, ...r })
  save()
  console.log(`${r.code === 0 ? "ok" : "FAILED (" + r.code + ")"} ${r.seconds ?? "-"}s${r.webkitRssMb ? "  WebKit " + r.webkitRssMb + " MB" : ""}`)
  if (r.code !== 0) console.log(r.output.split("\n").slice(-8).join("\n"))
  return r
}

try {
  await waitFor(/login: $/m, 10 * 60e3)
  report.loginPromptSeconds = secs(t0)
  console.log(`[${secs(t0)}s] login prompt`)
  send("root\n")
  // busybox ash prints "localhost:~# " then a cursor-position query (ESC [6n)
  await waitFor(/~# /, 120e3, out.length - 300)
  report.shellSeconds = secs(t0)
  console.log(`[${secs(t0)}s] root shell`)
  await sh("stty -echo; export PS1='# ' TERM=dumb", 60e3)

  await step("cpu", "uname -m; grep -o -w -E 'sse4_2|avx|avx2|bmi2' /proc/cpuinfo | sort -u | tr '\\n' ' '; free -m | head -2", 60e3)
  if (WISP && !BOOT_ONLY) {
    await step("network up", "ip link set eth0 up && udhcpc -i eth0 -q -n -t 10 && cat /etc/resolv.conf", 180e3)
    await step("repositories", "printf 'https://dl-cdn.alpinelinux.org/alpine/v3.19/main\\nhttps://dl-cdn.alpinelinux.org/alpine/v3.19/community\\n' > /etc/apk/repositories && apk update -q", 600e3)
    await step("apk add tools", "apk add -q bash curl libgcc libstdc++ ripgrep git ca-certificates", 900e3)
    await step("https works", "curl -sS -o /dev/null -w '%{http_code}' https://opencode.ai/", 300e3)

    // The live ISO's root is a tmpfs capped at half the RAM; the agents are
    // ~220 MB binaries each, so give it room.
    await step("grow root", "mount -o remount,size=85% / && df -m / | tail -1", 60e3)

    // Every agent command gets a hard limit inside the guest too, so one
    // that hangs cannot block the steps after it.
    const lim = (sec, cmd) => `timeout -s KILL ${sec} sh -c '${cmd.replace(/'/g, "'\\''")}'`
    const BASE = "env BUN_JSC_useDFGJIT=0 BUN_JSC_useFTLJIT=0"

    // OpenCode: the official installer picks the musl build and, without
    // AVX2, the baseline build.
    await step("install opencode", lim(900, "curl -fsSL https://opencode.ai/install | bash -s -- --no-modify-path 2>&1 | tail -2; ls -la ~/.opencode/bin"), 960e3)
    const oc = "~/.opencode/bin/opencode"
    // Bun's JavaScript engine (JSC) compiles hot code to x86 at run time,
    // which the emulator then has to translate again: compare its tiers.
    await step("opencode --version (default JIT)", "time " + lim(600, `${oc} --version`), 660e3)
    await step("opencode --version (baseline JIT only)", "time " + lim(600, `${BASE} ${oc} --version`), 660e3)
    await step("opencode --version (no JIT)", "time " + lim(600, `env BUN_JSC_useJIT=0 ${oc} --version`), 660e3)

    // Claude Code: the official native installer (musl on Alpine).
    await step("install claude code", lim(900, "curl -fsSL https://claude.ai/install.sh | bash 2>&1 | tail -3; ls -la ~/.local/bin"), 960e3)
    await step("claude --version (default JIT)", "time " + lim(600, "~/.local/bin/claude --version"), 660e3)
    await step("claude --version (baseline JIT only)", "time " + lim(600, `${BASE} ~/.local/bin/claude --version`), 660e3)
    await step("free space", "df -m / | tail -1; free -m | head -2", 60e3)

    // A real request to the free model, both ways.
    const ask = `--model ${MODEL} 'Reply with exactly: misty-ok'`
    await step("opencode run (default JIT)", "cd /tmp && mkdir -p w && cd w && time " + lim(1200, `${oc} run ${ask} 2>&1 | tail -3`), 1260e3)
    await step("opencode run (baseline JIT only)", "cd /tmp/w && time " + lim(1200, `${BASE} ${oc} run ${ask} 2>&1 | tail -3`), 1260e3)
  }
  await step("memory after", "free -m | head -2", 60e3)
} catch (e) {
  report.error = String(e.message).slice(-2000)
  console.log("error:", report.error)
}
report.totalSeconds = secs(t0)
delete report.sample
save()
await destroy()
process.exit(0)
