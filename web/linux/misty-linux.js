// Misty OS browser edition: one real x86-64 Linux machine per tab.
//
// v86_64 (a PC emulator with an x86-64-to-WebAssembly JIT) runs Alpine Linux
// x86_64. Normally the machine resumes from a saved state (state/, built by
// tool/browser-linux/make_state.mjs): already booted, logged in, with git,
// Python and Node installed. Without one it boots the official ISO.
//
// Its first two serial ports are Terminals; the third is Misty's own line
// to the guest (network, clock, window sizes). Internet comes through a Wisp
// proxy (TCP over a WebSocket); TLS stays end to end inside the guest.
// ~/Misty in the guest is Misty's home folder.
//
// window.mistyLinux:
//   start({ kind, wisp })      kind "base" or "agents" (more memory, OpenCode
//                              installed); starts once. Asking for "agents"
//                              while "base" runs moves to the larger machine.
//   attach() -> terminal       a free Terminal, or the first when all are taken
//   detach(terminal)
//   onData(terminal, fn) -> unsubscribe    output, one char per byte
//   send(terminal, text) / resize(terminal, rows, cols) / run(terminal, command)
//   screen(terminal)           what it printed so far
//   smallMemory                a phone or tablet: ask before starting "agents"
//   status, kind, resumed      "off" | "loading" | "booting" | "ready" | "failed"
//   onStatus(fn) -> unsubscribe   fn(status, detail); loading's detail is "42% of 61 MB"
//   shareWrite / shareRemove / sharePoll   the shared folder (see below)
(function () {
  const base = new URL("./", document.currentScript ? document.currentScript.src : location.href).href
  const statusListeners = new Set()
  let vm = null
  let starting = null
  let status = "off"
  let kindNow = ""
  let resumed = false
  let control = 2
  const terminals = [0, 1].map(() => ({ listeners: new Set(), backlog: "", pending: "", timer: null, users: 0, rows: 0, cols: 0 }))

  const setStatus = (s, detail) => {
    status = s
    for (const fn of statusListeners) { try { fn(s, detail) } catch (_) {} }
  }
  // One char per byte in, one byte per char out: the line carries UTF-8 as is.
  const sendBytes = (port, text) => { if (vm) vm.serial_send_bytes(port, Uint8Array.from(text, (c) => c.charCodeAt(0) & 255)) }
  const command = (text) => sendBytes(control, text + "\n")
  const emit = (t, text) => {
    // Everything printed so far, so a Terminal opened later sees the screen.
    t.backlog = (t.backlog + text).slice(-64 * 1024)
    for (const fn of t.listeners) { try { fn(text) } catch (_) {} }
  }
  const applySize = (port) => {
    const t = terminals[port]
    if (t.rows && t.cols && vm && status !== "loading") command(`stty -F /dev/ttyS${port} rows ${t.rows} cols ${t.cols}`)
  }

  // A tab that ran out of memory while Linux was starting would do so again
  // on every visit, so a start that never finished is remembered.
  const GUARD = "misty.linux.starting"
  const guard = (on) => { try { on ? localStorage.setItem(GUARD, String(Date.now())) : localStorage.removeItem(GUARD) } catch (_) {} }
  addEventListener("pagehide", () => guard(false)) // left on purpose; a crash gives no warning
  let crashedBefore = false
  try { crashedBefore = localStorage.getItem(GUARD) !== null } catch (_) {}

  // Safari before 26 (WebKit 18.x) crashes in its top WebAssembly tier on
  // the emulator's JIT-generated code; there the emulator interprets
  // instead: about four times slower, but it runs.
  function oldSafari() {
    const ua = navigator.userAgent
    if (!/AppleWebKit/.test(ua) || /Chrome|CriOS|Firefox|FxiOS|Edg/.test(ua)) return false
    const m = ua.match(/Version\/(\d+)/)
    return !!m && Number(m[1]) < 26
  }

  // ------------------------------------------------------------ saved state

  const within = (ms, promise, what) => {
    let timer
    return Promise.race([promise, new Promise((_, no) => { timer = setTimeout(() => no(new Error(`${what} took too long`)), ms) })])
      .finally(() => clearTimeout(timer))
  }

  /**
   * [url]'s bytes. On a phone's connection a request can stall for ever, so
   * one that stops sending for 20 seconds is dropped and asked again.
   */
  async function download(url, onProgress = () => {}) {
    for (let attempt = 1; ; attempt++) {
      const stop = new AbortController()
      try {
        const answer = await within(20000, fetch(url, { signal: stop.signal }), "The download")
        if (!answer.ok) throw new Error(`Linux download failed (${answer.status})`)
        const chunks = []
        let total = 0
        const reader = answer.body.getReader()
        for (;;) {
          const { done, value } = await within(20000, reader.read(), "The download")
          if (done) break
          chunks.push(value)
          onProgress(total += value.length)
        }
        const bytes = new Uint8Array(total)
        let at = 0
        for (const chunk of chunks) { bytes.set(chunk, at); at += chunk.length }
        return bytes
      } catch (e) {
        stop.abort()
        if (attempt === 4) throw e
        await new Promise((r) => setTimeout(r, attempt * 1000))
      }
    }
  }

  /** The saved machine as one buffer, or null when this site has none. */
  async function savedState(folder) {
    let manifest
    try {
      const answer = await within(20000, fetch(base + folder + "/manifest.json", { cache: "no-cache" }), "The download")
      if (!answer.ok) return null
      manifest = await answer.json()
    } catch (_) { return null }
    // Kept in the browser's own cache, so opening Linux again needs no
    // download. A new build has a new name; older ones are dropped.
    const name = `misty-linux-${folder}-${manifest.built}`
    let store = null
    try {
      for (const key of await caches.keys()) if (key.startsWith(`misty-linux-${folder}-2`) && key !== name) await caches.delete(key)
      store = await caches.open(name)
    } catch (_) {}
    const whole = new Uint8Array(manifest.rawBytes)
    const unpack = new DecompressionStream("gzip")
    const unpacked = (async () => {
      const reader = unpack.readable.getReader()
      let filled = 0
      for (;;) {
        const { done, value } = await reader.read()
        if (done) return filled
        whole.set(value, filled)
        filled += value.length
      }
    })()
    unpacked.catch(() => {}) // reported below, once the download is over
    const packed = unpack.writable.getWriter()
    const size = `${Math.max(1, Math.round(manifest.bytes / 1e6))} MB`
    let at = 0
    for (const part of manifest.parts) {
      const url = `${base}${folder}/${part}`
      const progress = (got) => setStatus("loading", `${Math.floor((at + got) * 100 / manifest.bytes)}% of ${size}`)
      const kept = store && await within(10000, store.match(url), "The cache").catch(() => null)
      let bytes = kept && new Uint8Array(await kept.arrayBuffer().catch(() => new ArrayBuffer(0)))
      if (!bytes || !bytes.length) {
        bytes = await download(url, progress)
        // Kept for next time; starting does not wait for it.
        if (store) store.put(url, new Response(new Blob([bytes]))).catch(() => {})
      }
      await packed.write(bytes)
      at += bytes.length
      progress(0)
    }
    if (at !== manifest.bytes) throw new Error("Linux download is incomplete")
    await packed.close()
    if (await unpacked !== manifest.rawBytes) throw new Error("Linux download is damaged")
    return { memoryMb: manifest.memoryMb, buffer: whole.buffer }
  }

  // --------------------------------------------------------------- starting

  const MEMORY = { base: 512, agents: 1024 }

  async function boot({ kind = "base", wisp = "wisps://wisp.mercurywork.shop/v86/" } = {}) {
    guard(true)
    if (vm) {
      // The larger machine replaces the smaller one; ~/Misty is this page's.
      const old = vm
      vm = null
      await old.destroy()
      for (const t of terminals) { t.backlog = t.pending = ""; emit(t, "\x1b[2J\x1b[H") }
    }
    known.clear()
    kindNow = kind
    setStatus("loading", "")
    const [wasm, bios, vgaBios, { V86 }, parts, saved] = await Promise.all([
      download(base + "v86/v86.wasm"), download(base + "v86/seabios.bin"), download(base + "v86/vgabios.bin"),
      import(base + "v86/libv86.mjs"), import(base + "machine.mjs"),
      savedState(kind === "agents" ? "state-agents" : "state").catch((e) => { console.warn("Misty Linux:", e); return null }),
    ])
    control = parts.CONTROL
    setStatus("booting")
    resumed = !!saved
    const next = new V86({
      ...parts.machine({ base, memoryMb: saved ? saved.memoryMb : MEMORY[kind], wisp }),
      wasm_path: URL.createObjectURL(new Blob([wasm], { type: "application/wasm" })),
      bios: { buffer: bios.buffer },
      vga_bios: { buffer: vgaBios.buffer },
      ...(saved ? {} : parts.bootDisk(base)),
      autostart: !saved,
      disable_jit: oldSafari(),
    })
    // Terminal output, in batches. A cold boot's own log-in is not shown.
    let shown = resumed
    terminals.forEach((t, port) => next.add_listener(`serial${port}-output-byte`, (byte) => {
      if (port === 0 && !shown) return
      t.pending += String.fromCharCode(byte)
      if (!t.timer) t.timer = setTimeout(() => { t.timer = null; const text = t.pending; t.pending = ""; emit(t, text) }, 16)
    }))
    let answer = ""
    const online = new Promise((resolve) => next.add_listener(`serial${control}-output-byte`, (byte) => {
      answer = (answer + String.fromCharCode(byte)).slice(-200)
      const m = answer.match(/MISTY_NET_(OK|FAILED)/)
      if (m) resolve(m[1] === "OK")
    }))
    await within(saved ? 60000 : 300000, new Promise((resolve) => next.add_listener("emulator-ready", resolve)), "Starting the emulator")
    vm = next
    if (saved) {
      parts.saveLongMode(vm)
      await vm.restore_state(saved.buffer)
      saved.buffer = null
      if (beforeRun) await beforeRun()
      vm.run()
    } else {
      if (beforeRun) await beforeRun()
      await coldBoot(next, parts)
      shown = true
      vm.serial0_send(parts.TAKE_TTYS0 + "\n")
    }
    command(parts.online())
    const connected = await within(90000, online, "The network").catch(() => false)
    terminals.forEach((_, port) => { applySize(port); if (saved) sendBytes(port, "\x0c") }) // Ctrl-L: draw the prompt
    await new Promise((r) => setTimeout(r, 400))
    setStatus("ready", connected ? "online" : "offline")
    setTimeout(() => { if (vm === next) guard(false) }, 15000)
  }

  /** Boots the ISO, logs in and sets it up like a saved machine (minus its packages). */
  async function coldBoot(machine, parts) {
    let seen = ""
    const listen = (byte) => { seen = (seen + String.fromCharCode(byte)).slice(-2000) }
    machine.add_listener("serial0-output-byte", listen)
    const wait = async (re) => { while (!re.test(seen)) await new Promise((r) => setTimeout(r, 100)) }
    await wait(/login: $/)
    machine.serial0_send("root\n")
    await wait(/~# /)
    let n = 0
    for (const line of ["mount -o remount,size=85% / 2>/dev/null", parts.SHARE, parts.REPOSITORIES, ...parts.TERMINAL_SETUP]) {
      n++
      machine.serial0_send(`${line}\necho STEP_""${n}_\n`)
      await wait(new RegExp(`STEP_${n}_`))
    }
    machine.remove_listener("serial0-output-byte", listen)
    // The control line answers once its shell has opened the port.
    let answer = ""
    const hear = (byte) => { answer = (answer + String.fromCharCode(byte)).slice(-200) }
    machine.add_listener(`serial${control}-output-byte`, hear)
    for (let i = 0; !/LINE_UP/.test(answer); i++) {
      if (i % 20 === 10) command('\necho LINE_""UP')
      await new Promise((r) => setTimeout(r, 100))
    }
    machine.remove_listener(`serial${control}-output-byte`, hear)
  }

  // Set by Misty: fills the shared folder before the guest runs.
  let beforeRun = null

  // ---------------------------------------------------------- shared folder
  //
  // The guest's ~/Misty is a 9p folder that lives in this page, so both sides
  // work on the same files. Misty's side (linux_share.dart) writes its files
  // in and polls for what the guest changed; "known" is what both sides agree
  // on, so nothing is copied back and forth.

  const MAX_FILE = 25 * 1024 * 1024
  const SKIP = new Set(["node_modules", "__pycache__", ".cache"])
  const known = new Map() // path -> "dir" or "mtime:size:version"
  const kind = (inode) => (inode.mode & 0xF000)
  const stamp = (inode) => kind(inode) === 0x4000 ? "dir" : `${inode.mtime}:${inode.size}:${inode.qid ? inode.qid.version : 0}`

  function folderFor(fs, parts) {
    let id = 0
    let path = ""
    for (const part of parts) {
      let next = fs.Search(id, part)
      if (next === -1) next = fs.CreateDirectory(part, id)
      path = path ? path + "/" + part : part
      known.set(path, "dir")
      id = next
    }
    return id
  }

  /** Puts a file (or, with null data, a folder) into the shared folder. */
  async function shareWrite(path, data) {
    const fs = vm && vm.fs9p
    if (!fs) return
    const parts = path.split("/").filter(Boolean)
    if (!data) { folderFor(fs, parts); return }
    const name = parts.pop()
    const parent = folderFor(fs, parts)
    let id = fs.Search(parent, name)
    if (id === -1) {
      id = await fs.CreateBinaryFile(name, parent, data)
    } else {
      const inode = fs.GetInode(id)
      await fs.set_data(id, new Uint8Array(data))
      inode.size = data.length
      inode.mtime = inode.ctime = Math.floor(Date.now() / 1000)
      if (inode.qid) inode.qid.version++
    }
    known.set(path, stamp(fs.GetInode(id)))
  }

  function shareRemove(path) {
    const fs = vm && vm.fs9p
    if (!fs) return
    try { fs.DeleteNode("/" + path) } catch (_) {}
    for (const key of [...known.keys()]) if (key === path || key.startsWith(path + "/")) known.delete(key)
  }

  /** What the guest changed since the last call: [{ path, kind, data }]. */
  async function sharePoll() {
    const fs = vm && vm.fs9p
    if (!fs) return []
    const now = new Map()
    const files = []
    let count = 0
    const walk = (id, prefix) => {
      for (const name of fs.GetChildren(id)) {
        if (SKIP.has(name) || ++count > 20000) continue
        const child = fs.Search(id, name)
        if (child === -1) continue
        const inode = fs.GetInode(child)
        const type = kind(inode)
        if (type !== 0x4000 && type !== 0x8000) continue
        const path = prefix + name
        now.set(path, stamp(inode))
        if (type === 0x4000) walk(child, path + "/")
        else files.push([path, child, inode.size])
      }
    }
    walk(0, "")
    const changes = []
    for (const [path, mark] of now) if (mark === "dir" && known.get(path) !== "dir") changes.push({ path, kind: "dir" })
    for (const [path, id, bytes] of files) {
      if (known.get(path) === now.get(path)) continue
      if (bytes > MAX_FILE) continue
      const data = bytes ? await fs.get_data(id, 0, bytes) : new Uint8Array(0)
      if (data) changes.push({ path, kind: "file", data: new Uint8Array(data) })
    }
    for (const path of known.keys()) if (!now.has(path)) changes.push({ path, kind: "gone" })
    known.clear()
    for (const [path, mark] of now) known.set(path, mark)
    return changes
  }

  window.mistyLinux = {
    get status() { return status },
    get kind() { return kindNow },
    get resumed() { return resumed },
    get crashedBefore() { return crashedBefore },
    // Phones and iPads close a tab long before the agents' 2 to 3 GB.
    get smallMemory() { return /iPhone|iPad|iPod|Android/.test(navigator.userAgent) || (/Macintosh/.test(navigator.userAgent) && navigator.maxTouchPoints > 1) },
    set beforeRun(fn) { beforeRun = fn },
    start(options = {}) {
      if (starting && !(options.kind === "agents" && kindNow === "base")) return starting
      const previous = starting || Promise.resolve()
      kindNow = options.kind || "base"
      crashedBefore = false
      starting = previous.catch(() => {}).then(() => boot(options)).catch((e) => {
        guard(false)
        starting = null
        setStatus("failed", String(e && e.message || e))
        throw e
      })
      return starting
    },
    attach() {
      const free = terminals.findIndex((t) => t.users === 0)
      const port = free < 0 ? 0 : free
      terminals[port].users++
      return port
    },
    detach(port) { terminals[port].users = Math.max(0, terminals[port].users - 1) },
    screen(port = 0) { return terminals[port].backlog },
    onData(port, fn) { terminals[port].listeners.add(fn); return () => terminals[port].listeners.delete(fn) },
    onStatus(fn) { statusListeners.add(fn); return () => statusListeners.delete(fn) },
    send: sendBytes,
    resize(port, rows, cols) {
      const t = terminals[port]
      if (t.rows === rows && t.cols === cols) return
      t.rows = rows
      t.cols = cols
      applySize(port)
    },
    run(port, text) { if (vm) vm.serial_send_bytes(port, new TextEncoder().encode(text + "\n")) },
    shareWrite, shareRemove, sharePoll,
  }
})()
