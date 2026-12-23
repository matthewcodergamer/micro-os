#!/usr/bin/env node
// Builds the ready-to-use Linux the browser edition resumes instead of
// booting: Alpine x86_64, logged in, its tools installed, Misty's shared
// folder mounted, saved as a gzipped emulator state in parts.
//
//   node make_state.mjs --linux build/web/linux --out build/web/linux/state \
//     [--wisp wisp://127.0.0.1:8000/wisp/] [--mem 512] [--packages "git python3"]
//     [--extra install-opencode.sh]
//
// --linux holds v86/ and alpine/. Without --wisp nothing can be installed.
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
const PACKAGES = arg("--packages", "bash curl git nano less python3 nodejs ripgrep ca-certificates")
// Larger programs for the agents' machine, as "name=install command" files.
const EXTRAS = (arg("--extra", "") || "").split(",").filter(Boolean)
  .map((file) => [path.basename(file), fs.readFileSync(file, "utf8").trim()])
const PART = 40 * 1024 * 1024 // GitHub Pages refuses files over 100 MB

const { V86 } = await import(pathToFileURL(path.join(LINUX, "v86/libv86.mjs")))
const config = await import(pathToFileURL(path.join(LINUX, "machine.mjs")))
const t0 = Date.now()
const secs = () => ((Date.now() - t0) / 1000).toFixed(1)

const vm = new V86({ ...config.machine({ base: LINUX + "/", memoryMb: MEM, wisp: WISP }), ...config.bootDisk(LINUX + "/"), autostart: true })
let out = ""
vm.add_listener("serial0-output-byte", (b) => { out += String.fromCharCode(b) })
const wait = async (re, ms, from = 0) => {
  const end = Date.now() + ms
  while (!re.test(out.slice(from))) {
    if (Date.now() > end) throw new Error(`no ${re} after ${ms / 1000}s; last output:\n${out.slice(-800)}`)
    await new Promise((r) => setTimeout(r, 100))
  }
}
let n = 0
const sh = async (cmd, ms = 60e3) => {
  const from = out.length
  const tag = `DONE${++n}`
  vm.serial0_send(`${cmd}; echo ${tag.slice(0, 4)}""${tag.slice(4)}:$?\n`)
  await wait(new RegExp(`${tag}:\\d+`), ms, from)
  const code = Number(out.slice(from).match(new RegExp(`${tag}:(\\d+)`))[1])
  console.log(`[${secs()}s] ${code === 0 ? "ok  " : "FAIL"} ${cmd.slice(0, 110)}`)
  if (code !== 0) throw new Error(`exit ${code}:\n${out.slice(from).slice(-1500)}`)
}

await wait(/login: $/, 300e3)
console.log(`[${secs()}s] booted`)
vm.serial0_send("root\n")
await wait(/~# /, 60e3)
await sh("stty -echo; export PS1='# '")
await sh("mount -o remount,size=92% /")
await sh(config.SHARE)
if (WISP) {
  await sh("ip link set eth0 up && udhcpc -i eth0 -q -n -t 10 >/dev/null 2>&1", 120e3)
  await sh(config.REPOSITORIES)
  await sh(`apk add -q --no-cache ${PACKAGES}`, 900e3)
  await sh("rm -rf /var/cache/apk/* /usr/lib/python3*/test /usr/lib/python3*/ensurepip")
  for (const [what, install] of EXTRAS) { console.log(what); await sh(install, 900e3) }
}
await sh("sync; echo 3 > /proc/sys/vm/drop_caches; sleep 1; free -m; df -m /")
console.log(out.slice(-700).split("\n").filter((l) => /Mem|tmpfs|rootfs/.test(l)).join("\n"))
// Heredocs cannot be followed by "; echo", so they get a line of their own.
for (const line of config.TERMINAL_SETUP) { vm.serial0_send(line + "\n"); await sh("true") }
let control = ""
vm.add_listener(`serial${config.CONTROL}-output-byte`, (b) => { control += String.fromCharCode(b) })
// Asked again until it answers: the shell may still be opening the port.
const ask = () => vm.serial_send_bytes(config.CONTROL, new TextEncoder().encode('\necho CONTROL_""UP\n'))
await new Promise((r) => setTimeout(r, 1000))
ask()
vm.serial0_send(config.TAKE_TTYS0 + "\n")
const readyFrom = out.length
await wait(/misty.*[%$#] ?(\x1b\[6n)?$/s, 30e3, readyFrom)
for (let i = 0; !/CONTROL_UP/.test(control); i++) {
  if (i % 30 === 29) ask()
  if (i > 300) throw new Error(`no answer on the control line: ${JSON.stringify(control)}`)
  await new Promise((r) => setTimeout(r, 100))
}
await new Promise((r) => setTimeout(r, 1500))

await vm.stop()
config.saveLongMode(vm)
const state = Buffer.from(await vm.save_state())
fs.mkdirSync(OUT, { recursive: true })
// gzip, which the browser unpacks itself: the emulator's own zstd would
// unpack inside its memory, which then stays that much larger for good.
const packed = zlib.gzipSync(state, { level: Number(arg("--level", 9)) })
const parts = []
for (let i = 0; i < packed.length; i += PART) {
  const name = `state.${String(parts.length).padStart(2, "0")}.bin`
  fs.writeFileSync(path.join(OUT, name), packed.subarray(i, i + PART))
  parts.push(name)
}
const manifest = { memoryMb: MEM, bytes: packed.length, rawBytes: state.length, parts, packages: WISP ? PACKAGES : "", built: new Date().toISOString() }
fs.writeFileSync(path.join(OUT, "manifest.json"), JSON.stringify(manifest, null, 1))
console.log(`[${secs()}s] state ${(state.length / 1e6).toFixed(0)} MB -> ${(packed.length / 1e6).toFixed(0)} MB in ${parts.length} part(s)`)
process.exit(0)
