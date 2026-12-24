#!/usr/bin/env node
// Saves a ready-to-use Linux, which the browser edition resumes instead of
// booting: Alpine x86_64 from Misty's software disk, its Terminals open and,
// with --agent opencode, OpenCode already running in the second one. (Its
// start is minutes of work for the emulator, and most of the memory a tab
// needs is code compiled for it; a resumed tab skips both.)
//
//   node make_state.mjs --linux build/web/linux --disk disk.sqfs \
//     --out build/web/linux/state [--wisp wisp://127.0.0.1:8000/wisp/] \
//     [--mem 512] [--agent opencode]
//
// --linux holds v86/, boot/ and disk/.
import fs from "node:fs"
import path from "node:path"
import zlib from "node:zlib"
import { pathToFileURL } from "node:url"

const args = process.argv.slice(2)
const arg = (name, def) => { const i = args.indexOf(name); return i >= 0 ? args[i + 1] : def }
const LINUX = path.resolve(arg("--linux", "build/web/linux"))
const OUT = path.resolve(arg("--out", path.join(LINUX, "state")))
const WISP = arg("--wisp", "")
const MEM = Number(arg("--mem", 512))
const AGENT = arg("--agent", "")
const PART = 4 * 1024 * 1024 // small: the page holds one or two of them while it unpacks

const { V86 } = await import(pathToFileURL(path.join(LINUX, "v86/libv86.mjs")))
const config = await import(pathToFileURL(path.join(LINUX, "machine.mjs")))
const disk = fs.openSync(arg("--disk", "disk.sqfs"), "r")
const diskBytes = fs.fstatSync(disk).size
const t0 = Date.now()
const secs = () => ((Date.now() - t0) / 1000).toFixed(1)
const sleep = (ms) => new Promise((r) => setTimeout(r, ms))

const vm = new V86({
  ...config.machine({ base: LINUX + "/", memoryMb: MEM, wisp: WISP, diskBytes }),
  ...config.bootKernel(LINUX + "/"),
  autostart: false,
})
await new Promise((r) => vm.add_listener("emulator-ready", r))
config.tune(vm)
let lastRead = Date.now()
const pieces = new Set()
config.streamDisk(vm, async (i) => {
  lastRead = Date.now()
  pieces.add(i)
  const piece = new Uint8Array(Math.min(config.CHUNK, diskBytes - i * config.CHUNK))
  fs.readSync(disk, piece, 0, piece.length, i * config.CHUNK)
  return piece
})
const out = ["", "", ""]
out.forEach((_, port) => vm.add_listener(`serial${port}-output-byte`, (b) => { out[port] += String.fromCharCode(b) }))
const wait = async (port, re, ms, from = 0) => {
  for (const end = Date.now() + ms; !re.test(out[port].slice(from)); await sleep(100)) {
    if (Date.now() > end) throw new Error(`no ${re} after ${ms / 1000}s; last output:\n${out[port].slice(-1500)}`)
  }
}
const send = (port, text) => vm.serial_send_bytes(port, new TextEncoder().encode(text + "\n"))
let n = 0
/** Runs [command] on the control line and returns what it printed. */
const sh = async (command, ms = 60e3) => {
  const from = out[config.CONTROL].length
  send(config.CONTROL, `${command}; echo END_""${++n}_`)
  await wait(config.CONTROL, new RegExp(`END_${n}_`), ms, from)
  return out[config.CONTROL].slice(from).replace(/END_\d+_\s*$/, "").trim()
}

vm.run()
await wait(config.CONTROL, /CONTROL_UP/, 400e3)
await wait(0, /misty.*% ?$/s, 60e3)
console.log(`[${secs()}s] booted`)
if (WISP) {
  const answer = await sh(config.online(config.randomSeed()), 120e3)
  if (!/MISTY_NET_OK/.test(answer)) throw new Error("the guest has no internet: " + answer)
  console.log(`[${secs()}s] online`)
}
let prologue = ""
if (AGENT) {
  // A size no window has, so the first real one makes it draw everything.
  await sh(`stty -F /dev/ttyS${config.AGENT_TERMINAL} rows 31 cols 77`)
  // OpenCode's animations redraw the whole screen twenty times a second while
  // a model answers; emulated, that is most of the processor.
  await sh(`f=/root/.config/opencode/cli.json; [ -e $f ] || { mkdir -p /root/.config/opencode; echo '{"animations": false}' > $f; }`)
  const from = out[config.AGENT_TERMINAL].length
  send(config.AGENT_TERMINAL, `misty-agent ${AGENT}`)
  await wait(config.AGENT_TERMINAL, /Ask anything/, 1500e3, from)
  console.log(`[${secs()}s] ${AGENT} is open`)
  // What is on the screen goes before what the server does behind it.
  console.log(await sh(`renice -n -10 -p $(pgrep -o -f 'opencode --standalone'); renice -n 5 -p $(pgrep -o -f 'opencode serve'); ps -o pid,nice,args | grep opencode`))
  // Its model list and first-run files come in now. Whatever it still has to
  // do when the machine is saved, every phone does again: wait until it is
  // idle, and say what it is busy with if that never happens.
  let last = null
  for (let i = 0, quiet = 0; quiet < 3 && i < 40; i++) {
    const [, ...now] = (await sh("sleep 10; head -1 /proc/stat")).match(/cpu +(\d+) (\d+) (\d+) (\d+)/).map(Number)
    if (last) {
      const spent = now.map((ticks, k) => ticks - last[k])
      const busy = 1 - spent[3] / spent.reduce((a, b) => a + b)
      quiet = busy < 0.25 ? quiet + 1 : 0
      if (i % 5 === 1 || quiet) console.log(`[${secs()}s] processor ${Math.round(busy * 100)}% busy`)
    }
    last = now
  }
  console.log(await sh("top -b -d 5 -n 2 | grep opencode | tail -2"))
  // The modes it switched its terminal to (alternate screen, mouse...), for
  // the Terminal window that is attached to it later.
  // Only the DEC modes: a terminal that lacks the newer keyboard ones can take
  // them for something else ("CSI > 4 ; 1 m" for underlined text).
  const modes = new Map()
  for (const [, numbers, value] of out[config.AGENT_TERMINAL].slice(from).matchAll(/\x1b\[\?([\d;]+)([hl])/g)) {
    for (const mode of numbers.split(";")) if (mode !== "2026") modes.set(mode, value)
  }
  prologue = [...modes].map(([mode, value]) => `\x1b[?${mode}${value}`).join("") + "\x1b[0m"
}
/**
 * Ends every connection to the internet, and waits until none comes back. A
 * request that was on its way when the machine was saved never gets an answer
 * on the phone, and OpenCode waits for it: that cost minutes, or for ever.
 */
async function hangUp() {
  for (let i = 0, quiet = 0; quiet < 4 && i < 40; i++) {
    const open = config.closeConnections(vm)
    if (open) console.log(`[${secs()}s] closed ${open} connection(s) to the internet`)
    quiet = open ? 0 : quiet + 1
    await sleep(1000)
  }
}
/**
 * One whole conversation, with a tool or two. Without it the first message on
 * a phone needs another 150 pieces of the disk and half a minute of work that
 * the second one does not. Then it is deleted, with what it made. When the
 * model does not answer (its free limit), most of that has still happened.
 */
async function answerOnce(port, size, key) {
  const since = (from) => out[port].slice(from).replace(/\x1b\[[\d;?<>= ]*[A-Za-z]/g, " ")
  const until = async (re, from, most) => {
    for (const end = Date.now() + most; Date.now() < end; await sleep(250)) if (re.test(since(from))) return true
    return false
  }
  await size(40, 49)
  await sleep(4000)
  let from = out[port].length
  const begun = Date.now()
  key("Write hi into hello.txt, read it back and say done.")
  await sleep(6000)
  key("\r")
  // The line under a finished answer: "Build · DeepSeek V4.1 Flash · 12s".
  const ended = await until(/·\s+(\d+m\s*)?\d+(\.\d+)?\s*m?s\b|free.{0,20}limit|usage limit/i, from, 300e3)
  console.log(`[${secs()}s] the first message ${ended ? "was answered" : "had no answer"} after ${Math.round((Date.now() - begun) / 1000)} s`)
  await sleep(15000) // Smart Mode may still ask it to check its work
  await until(/·\s+(\d+m\s*)?\d+(\.\d+)?\s*m?s\b/i, out[port].length, 60e3)
  console.log(JSON.stringify(since(from).replace(/\s+/g, " ").slice(-700)))
  for (let i = 0; i < 2; i++) { key("\x1b"); await sleep(1500) } // stops it, if it still runs
  await sleep(3000)
  from = out[port].length
  key("\x18n") // a new conversation
  await until(/Ask anything/, from, 60e3)
  await sleep(3000)
  for (let left = 4; left > 0; left--) {
    from = out[port].length
    key("\x18l") // the list of them
    if (!(await until(/Search sessions|No sessions/, from, 60e3))) continue
    await sleep(3000)
    if (/No sessions/.test(since(from))) break
    key("\x04")
    await until(/again to confirm/, from, 30e3)
    key("\x04")
    const gone = await until(/No sessions/, from, 30e3)
    key("\x1b")
    await sleep(3000)
    if (gone) break
  }
  const gone = /No sessions/.test(since(from))
  key("\x1b")
  await sleep(2000)
  await sh("rm -rf /root/Misty/Projects/hello.txt /root/Misty/Projects/.misty; ls -la /root/Misty/Projects")
  console.log(`[${secs()}s] the conversation ${gone ? "is deleted" : "MAY STILL BE THERE"}`)
}

await hangUp()
console.log(await sh("sync; echo 3 > /proc/sys/vm/drop_caches; sleep 1; free -m; ps -o pid,rss,args | grep -v '\\['; cat /sys/block/zram0/mm_stat"))
if (AGENT) {
  // Without its files' pages the program cannot even draw: a phone that just
  // downloaded the machine would fetch another 25 MB in a hundred requests,
  // for a minute, before anything showed. So it is used a little here, as it
  // will be there, and what that needs is saved with it.
  pieces.clear()
  const port = config.AGENT_TERMINAL
  const settle = async (quiet, most) => { for (const end = Date.now() + most; Date.now() < end && Date.now() - lastRead < quiet;) await sleep(250) }
  const size = (rows, cols) => sh(`stty -F /dev/ttyS${port} rows ${rows} cols ${cols}`)
  const key = (text) => vm.serial_send_bytes(port, new TextEncoder().encode(text))
  await sh("cat /sys/block/sda/queue/read_ahead_kb > /tmp/ra; echo 32 > /sys/block/sda/queue/read_ahead_kb")
  for (const [rows, cols] of [[44, 49], [40, 120]]) {
    const from = out[port].length
    await size(rows, cols)
    await wait(port, /Ask anything|ctrl\+p/, 300e3, from)
    await settle(6000, 60e3)
  }
  for (const text of [..."hello"]) { key(text); await sleep(1500) }
  await settle(4000, 60e3)
  for (let i = 0; i < 5; i++) { key("\x7f"); await sleep(700) }
  // What the page asks of every machine that wakes up.
  if (WISP) await sh(config.online(config.randomSeed()), 120e3)
  if (WISP) await answerOnce(port, size, key)
  await size(31, 77)
  await settle(12000, 180e3)
  await sh("cat /tmp/ra > /sys/block/sda/queue/read_ahead_kb; rm /tmp/ra")
  console.log(`[${secs()}s] ${AGENT} was used a little: ${pieces.size} pieces of the disk`)
  console.log(await sh("free -m"))
}
// Using it opened new ones. Without its network card nothing can start in the
// last moment either; waking up brings the card back.
await hangUp()
await sh("ip link set eth0 down")
config.closeConnections(vm)
await sleep(1500)
const left = await sh("cat /proc/net/tcp /proc/net/tcp6 2>/dev/null | awk '$4 != \"0A\" && $2 ~ /:/ && $3 !~ /^0100007F|^0+:/ {print \"left open:\", $2, $3, $4}'")
console.log(left || "no connection to the internet is left")

await vm.stop()
const { state, memory } = await config.saveMachine(vm)
fs.mkdirSync(OUT, { recursive: true })
// gzip, which the browser unpacks itself: the emulator's own zstd would
// unpack inside its memory, which then stays that much larger for good.
const level = Number(arg("--level", 9))
fs.writeFileSync(path.join(OUT, "devices.bin"), zlib.gzipSync(state, { level }))
const packed = zlib.gzipSync(memory, { level })
const parts = []
for (let i = 0; i < packed.length; i += PART) {
  const name = `memory.${String(parts.length).padStart(2, "0")}.bin`
  fs.writeFileSync(path.join(OUT, name), packed.subarray(i, i + PART))
  parts.push(name)
}
const manifest = { memoryMb: MEM, devices: "devices.bin", bytes: packed.length, rawBytes: memory.length, parts, agent: AGENT, prologue, built: new Date().toISOString() }
fs.writeFileSync(path.join(OUT, "manifest.json"), JSON.stringify(manifest, null, 1))
console.log(`[${secs()}s] devices ${(state.length / 1e6).toFixed(1)} MB, memory ${(memory.length / 1e6).toFixed(0)} MB -> ${(packed.length / 1e6).toFixed(0)} MB in ${parts.length} part(s)`)
process.exit(0)
