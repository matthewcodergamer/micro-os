// Misty OS browser edition: one real x86-64 Linux machine per tab.
//
// v86_64 (a PC emulator with an x86-64-to-WebAssembly JIT) runs Alpine Linux
// x86_64. Its software (git, Python, Node, OpenCode) is on a disk that is
// fetched in pieces as it is read (disk/, tool/browser-linux/rootfs.sh), and
// normally the machine resumes from a saved state (state/, state-opencode/,
// built by tool/browser-linux/make_state.mjs): already booted, with OpenCode
// already open in the second one. Without a state it boots from the disk.
//
// Its first two serial ports are Terminals; the third is Misty's own line
// to the guest (network, clock, window sizes). Internet comes through a Wisp
// proxy (TCP over a WebSocket); TLS stays end to end inside the guest.
// ~/Misty in the guest is Misty's home folder.
//
// window.mistyLinux:
//   start({ kind, wisp })      kind "base", "opencode" (OpenCode is open in
//                              its second Terminal) or "claude" (more memory);
//                              starts once. Asking for a later one in that
//                              list moves to that machine.
//   covers(kind)               the machine that runs is enough for [kind]
//   attach(program) -> terminal   the one [program] is open in, else a free
//                              one, else the first
//   program(terminal)          the full-screen program open there, or ""
//   detach(terminal)
//   onData(terminal, fn) -> unsubscribe    output, one char per byte
//   send(terminal, text) / resize(terminal, rows, cols) / run(terminal, command)
//   screen(terminal)           what it printed so far
//   wants(rows, cols)          the size of the window that waits for it
//   smallMemory                a phone or tablet: ask before starting "claude"
//   status, kind, resumed      "off" | "loading" | "booting" | "ready" | "failed"
//   onStatus(fn) -> unsubscribe   fn(status, detail); loading's detail is "42% of 61 MB",
//                              booting's is how long it has been waking, "12 s"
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
  // fresh: a program drew itself for the window that is about to be attached.
  const terminals = [0, 1].map(() => ({ listeners: new Set(), backlog: "", pending: "", timer: null, users: 0, rows: 0, cols: 0, program: "", modes: "", fresh: false }))
  let wanted = { rows: 0, cols: 0 }

  const setStatus = (s, detail) => {
    status = s
    for (const fn of statusListeners) { try { fn(s, detail) } catch (_) {} }
  }
  // One char per byte in, one byte per char out: the line carries UTF-8 as is.
  // OpenCode's server does small jobs all the time. A computer does not notice
  // them, but emulated they keep most of the processor busy, and a phone's
  // battery pays for it. The one on the saved machine is paused while its
  // screen stands still, nobody types and nothing arrives from the network,
  // and goes on at the first sign of any of them. After Return it gets longer:
  // OpenCode's animations are off here (each redraws the whole screen, twenty
  // times a second), so a model that is thinking shows nothing at all.
  let active = Date.now()
  let patience = 25000
  let resting = false
  function wake() {
    active = Date.now()
    if (!resting) return
    resting = false
    command("pkill -CONT -o -f 'opencode serve'")
  }
  setInterval(() => {
    if (resting || status !== "ready" || Date.now() - active < patience || !terminals.some((t) => t.program === "opencode")) return
    resting = true
    patience = 25000
    command("pkill -STOP -o -f 'opencode serve'")
  }, 5000)

  const sendBytes = (port, text) => { if (vm) vm.serial_send_bytes(port, Uint8Array.from(text, (c) => c.charCodeAt(0) & 255)) }
  const command = (text) => sendBytes(control, text + "\n")
  const emit = (t, text) => {
    // Everything printed so far, so a Terminal opened later sees the screen.
    t.backlog = (t.backlog + text).slice(-64 * 1024)
    if (t.program) wake()
    if (text.includes("\x1b[?1049l")) t.program = "" // it left the full screen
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
  // A phone stops a page it does not show. When it goes on, its link to the
  // proxy may be dead without having been told, and the guest's clock is late.
  let relink = () => {}
  const phone = /iPhone|iPad|iPod|Android/.test(navigator.userAgent) || (/Macintosh/.test(navigator.userAgent) && navigator.maxTouchPoints > 1)
  if (phone) {
    let beat = Date.now()
    setInterval(() => {
      const stopped = Date.now() - beat
      beat = Date.now()
      if (stopped < 20000 || status !== "ready") return
      relink()
      command(`date -s @${Math.floor(Date.now() / 1000)} >/dev/null`)
    }, 2000)
  }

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
  async function download(url, onProgress = () => {}, options = {}) {
    for (let attempt = 1; ; attempt++) {
      const stop = new AbortController()
      try {
        const answer = await within(20000, fetch(url, { ...options, signal: stop.signal }), "The download")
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

  // Everything here is kept as plain bytes, not as Blobs: WebKit backs those
  // with files, and now and then cannot read one back.
  async function gunzip(bytes) {
    const unpack = new DecompressionStream("gzip")
    const writer = unpack.writable.getWriter()
    writer.write(bytes).catch(() => {}) // the reading side reports it
    writer.close().catch(() => {})
    return new Uint8Array(await new Response(unpack.readable).arrayBuffer())
  }
  /** What the browser kept of [url], or null: gone or unreadable is the same. */
  const cached = (store, url) => !store ? Promise.resolve(null)
    : within(10000, store.match(url).then((r) => r && r.arrayBuffer()), "The cache")
      .then((bytes) => bytes && bytes.byteLength ? new Uint8Array(bytes) : null)
      .catch(() => null)

  /**
   * The saved machine in [folder], or null when this site has none: its
   * manifest, its devices' state, and [memory], which passes the guest's
   * memory on in pieces as it arrives.
   */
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
    async function part(file, onProgress) {
      const url = `${base}${folder}/${file}?${encodeURIComponent(manifest.built)}`
      const kept = await cached(store, url)
      if (kept) return kept
      const bytes = await download(url, onProgress)
      // Kept for next time; starting does not wait for it.
      if (store) store.put(url, new Response(bytes)).catch(() => {})
      return bytes
    }
    async function memory(write) {
      const unpack = new DecompressionStream("gzip")
      let missing = -1
      const unpacked = (async () => {
        const reader = unpack.readable.getReader()
        for (;;) {
          const { done, value } = await reader.read()
          if (done) return
          missing = write(value)
        }
      })()
      unpacked.catch(() => {}) // reported below, once the download is over
      const packed = unpack.writable.getWriter()
      const size = `${Math.max(1, Math.round(manifest.bytes / 1e6))} MB`
      const got = manifest.parts.map(() => 0)
      const get = (i) => {
        const bytes = part(manifest.parts[i], (count) => {
          got[i] = count
          setStatus("loading", `${Math.floor(got.reduce((a, b) => a + b) * 100 / manifest.bytes)}% of ${size}`)
        })
        bytes.catch(() => {}) // reported when its turn comes
        return bytes
      }
      // Small parts, three at a time: little to hold, and no waiting between.
      const queue = []
      let at = 0
      for (let i = 0; i < manifest.parts.length; i++) {
        while (queue.length < 3 && i + queue.length < manifest.parts.length) queue.push(get(i + queue.length))
        const bytes = await queue.shift()
        for (let from = 0; from < bytes.length; from += 256 * 1024) await packed.write(bytes.subarray(from, from + 256 * 1024))
        got[i] = bytes.length
        at += bytes.length
      }
      setStatus("loading", `100% of ${size}`)
      if (at !== manifest.bytes) throw new Error("Linux download is incomplete")
      await packed.close()
      await unpacked
      if (missing !== 0) throw new Error("Linux download is damaged")
    }
    const devices = await gunzip(await part(manifest.devices))
    return { manifest, devices, memory }
  }

  // ---------------------------------------------------------- software disk
  //
  // Pieces come from the browser's cache, or are downloaded when the guest
  // first reads them. Only a few stay unpacked in memory: the guest keeps
  // what it uses in its own.

  const UNPACKED = 16 // pieces of 512 KB
  const DISK_CACHE = "misty-linux-disk"

  async function softwareDisk() {
    const { bytes, files } = JSON.parse(new TextDecoder().decode(await download(base + "disk/disk.json", undefined, { cache: "no-cache" })))
    let store = null
    try { store = await caches.open(DISK_CACHE) } catch (_) {}
    const recent = new Map() // piece -> promise of its bytes, oldest first
    let ahead = -1

    async function load(i) {
      const url = base + "disk/" + files[i]
      const kept = await cached(store, url)
      if (kept) try { return await gunzip(kept) } catch (_) { /* damaged: fetched again */ }
      // The guest waits for its disk however long that takes: a phone that was
      // offline for a minute goes on where it was.
      for (let attempt = 1; ; attempt++) {
        try {
          const packed = await download(url)
          const bytes = await gunzip(packed)
          if (store) store.put(url, new Response(packed)).catch(() => {})
          return bytes
        } catch (e) {
          if (/\(404\)/.test(e.message)) { setStatus("failed", "Misty was updated. Reload this page."); throw e }
          await new Promise((r) => setTimeout(r, Math.min(attempt, 10) * 1000))
        }
      }
    }
    function piece(i) {
      let found = recent.get(i)
      if (found) recent.delete(i)
      else (found = load(i)).catch(() => recent.delete(i))
      recent.set(i, found)
      if (recent.size > UNPACKED) recent.delete(recent.keys().next().value)
      return found
    }
    function read(i) {
      const found = piece(i)
      // Programs are read front to back: fetch the next pieces meanwhile.
      if (i === ahead + 1) for (const next of [i + 1, i + 2, i + 3]) if (next < files.length && !recent.has(next)) piece(next)
      ahead = i
      return found
    }
    /** Drops pieces of older builds from the browser's cache. */
    async function tidy() {
      if (!store) return
      for (const key of await caches.keys()) if (key.startsWith("misty-linux-state-agents-")) await caches.delete(key)
      const current = new Set(files.map((file) => base + "disk/" + file))
      for (const request of await store.keys()) if (!current.has(request.url)) await store.delete(request)
    }
    return { bytes, read, tidy }
  }

  // --------------------------------------------------------------- starting

  const MACHINES = {
    base: { memoryMb: 512, state: "state" },
    opencode: { memoryMb: 512, state: "state-opencode" },
    claude: { memoryMb: 1024, state: "state-claude" },
  }
  const RANK = Object.keys(MACHINES)
  const covers = (kind) => RANK.indexOf(kindNow) >= RANK.indexOf(kind || "base")

  async function boot({ kind = "base", wisp = "wisps://wisp.mercurywork.shop/v86/" } = {}) {
    guard(true)
    if (vm) {
      // The larger machine replaces the smaller one; ~/Misty is this page's.
      const old = vm
      vm = null
      await old.destroy()
      for (const t of terminals) { t.backlog = t.pending = t.program = ""; t.fresh = false; emit(t, "\x1bc") }
      resting = false
    }
    known.clear()
    kindNow = kind
    setStatus("loading", "")
    const [wasm, bios, vgaBios, { V86 }, parts, disk, saved] = await Promise.all([
      download(base + "v86/v86.wasm"), download(base + "v86/seabios.bin"), download(base + "v86/vgabios.bin"),
      import(base + "v86/libv86.mjs"), import(base + "machine.mjs"), softwareDisk(),
      savedState(MACHINES[kind].state).catch((e) => { console.warn("Misty Linux:", e); return null }),
    ])
    control = parts.CONTROL
    if (!saved) setStatus("booting")
    resumed = !!saved
    const next = new V86({
      ...parts.machine({ base, memoryMb: saved ? saved.manifest.memoryMb : MACHINES[kind].memoryMb, wisp, diskBytes: disk.bytes }),
      wasm_path: URL.createObjectURL(new Blob([wasm], { type: "application/wasm" })),
      bios: { buffer: bios.buffer },
      vga_bios: { buffer: vgaBios.buffer },
      ...(saved ? {} : parts.bootKernel(base)),
      autostart: false,
      disable_jit: oldSafari(),
    })
    // Terminal output, in batches. The kernel's own messages are not shown.
    let shown = resumed
    terminals.forEach((t, port) => next.add_listener(`serial${port}-output-byte`, (byte) => {
      if (!shown) return
      t.pending += String.fromCharCode(byte)
      if (!t.timer) t.timer = setTimeout(() => { t.timer = null; const text = t.pending; t.pending = ""; emit(t, text) }, 16)
    }))
    let answer = ""
    let heard = () => {}
    next.add_listener(`serial${control}-output-byte`, (byte) => { answer = (answer + String.fromCharCode(byte)).slice(-200); heard() })
    const hear = (re) => new Promise((resolve) => { heard = () => { const m = answer.match(re); if (m) resolve(m) }; heard() })
    await within(saved ? 60000 : 300000, new Promise((resolve) => next.add_listener("emulator-ready", resolve)), "Starting the emulator")
    vm = next
    parts.tune(vm)
    relink = parts.mendNetwork(vm, wisp)
    // What a server sends back; bare acknowledgements do not count.
    vm.add_listener("net0-receive", (packet) => { if (packet?.length > 120 && !resting) active = Date.now() })
    parts.streamDisk(vm, disk.read)
    if (saved) {
      await saved.memory(await parts.resumeMachine(vm, saved.devices))
      setStatus("booting")
      if (saved.manifest.agent) {
        const t = terminals[parts.AGENT_TERMINAL]
        t.program = saved.manifest.agent
        t.modes = saved.manifest.prologue
        emit(t, t.modes)
      }
    }
    if (beforeRun) await beforeRun()
    vm.run()
    // The program that is open draws itself for the window that waits, before
    // anything else is asked of the machine; until it has, nobody is told that
    // it is ready, and the window can say how long it has been waking.
    let drawn = null
    if (saved && saved.manifest.agent && wanted.rows) {
      const t = terminals[parts.AGENT_TERMINAL]
      const since = Date.now()
      const clock = setInterval(() => setStatus("booting", `${Math.round((Date.now() - since) / 1000)} s`), 1000)
      let printed = 0
      const drew = new Promise((resolve) => t.listeners.add(function first(text) {
        if ((printed += text.length) < 600) return
        t.listeners.delete(first)
        setTimeout(resolve, 250) // the rest of the picture
      }))
      drawn = within(300000, drew, "Waking " + saved.manifest.agent).finally(() => clearInterval(clock))
      drawn.catch(() => {})
      Object.assign(t, wanted, { fresh: true })
      applySize(parts.AGENT_TERMINAL)
    }
    if (!saved) {
      await within(600000, hear(/CONTROL_UP/), "Starting Linux")
      shown = true
    }
    // In the background: it can take a minute and a half without a network,
    // and the control shell has to pass on window sizes meanwhile.
    command(`(${parts.online(parts.randomSeed())}) &`)
    const network = within(90000, hear(/MISTY_NET_(OK|FAILED)/), "The network").then((m) => m[1] === "OK", () => false)
    if (drawn) {
      await drawn
      terminals.forEach((t, port) => { if (!t.program) sendBytes(port, "\x0c") })
      setStatus("ready", "")
    } else {
      const connected = await network
      // A program redraws when its window's size arrives; a shell on Ctrl-L.
      terminals.forEach((t, port) => { applySize(port); if (!t.program) sendBytes(port, "\x0c") })
      await new Promise((r) => setTimeout(r, 400))
      setStatus("ready", connected ? "online" : "offline")
    }
    setTimeout(() => { if (vm === next) guard(false) }, 15000)
    setTimeout(() => disk.tidy().catch(() => {}), 60000)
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
    // Phones and iPads close a tab before Claude Code's machine has its 2 GB.
    smallMemory: phone,
    set beforeRun(fn) { beforeRun = fn },
    start(options = {}) {
      if (starting && covers(options.kind)) return starting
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
    covers: (kind) => status !== "off" && status !== "failed" && covers(kind),
    program(port) { return terminals[port].program },
    attach(program) {
      const open = program ? terminals.findIndex((t) => t.program === program) : -1
      const free = terminals.findIndex((t) => t.users === 0 && !t.program)
      const port = open >= 0 ? open : free < 0 ? 0 : free
      const t = terminals[port]
      if (open >= 0 && t.fresh) {
        t.fresh = false
      } else if (open >= 0) {
        // A new window needs the whole picture again: the program draws it
        // when its size changes, so the size is one row off until the window
        // tells its own.
        t.backlog = t.modes
        if (t.rows) command(`stty -F /dev/ttyS${port} rows ${t.rows - 1} cols ${t.cols}`)
        t.rows = 0
      }
      t.users++
      return port
    },
    detach(port) { terminals[port].users = Math.max(0, terminals[port].users - 1) },
    screen(port = 0) { return terminals[port].backlog },
    wants(rows, cols) { wanted = { rows, cols } },
    // Somebody is about to use the program: its server needs a few seconds to
    // catch up after a rest, and can do that while a message is written.
    stir() { if (status === "ready") wake() },
    onData(port, fn) { terminals[port].listeners.add(fn); return () => terminals[port].listeners.delete(fn) },
    onStatus(fn) { statusListeners.add(fn); return () => statusListeners.delete(fn) },
    send(port, text) {
      if (terminals[port].program) wake()
      if (text.includes("\r")) patience = 240000
      sendBytes(port, text)
    },
    resize(port, rows, cols) {
      const t = terminals[port]
      if (t.rows === rows && t.cols === cols) return
      t.rows = rows
      t.cols = cols
      if (t.program) wake()
      applySize(port)
    },
    run(port, text) { if (vm) vm.serial_send_bytes(port, new TextEncoder().encode(text + "\n")) },
    shareWrite, shareRemove, sharePoll,
  }
})()
