// Misty OS browser edition: one real x86-64 Linux machine per tab.
//
// v86_64 (a PC emulator with an x86-64-to-WebAssembly JIT) boots Alpine
// Linux x86_64 from its official ISO, straight into the kernel, with the
// console on the first serial port. Misty's Terminal talks to that serial
// port. Internet comes through a Wisp proxy (TCP over a WebSocket), so TLS
// stays end to end inside the guest.
//
// window.mistyLinux:
//   start({ memoryMb, wisp })  boots once; later calls return the same promise
//   onData(fn) -> unsubscribe  serial output as strings
//   send(text)                 keyboard input
//   status                     "off" | "loading" | "booting" | "ready" | "failed"
//   onStatus(fn) -> unsubscribe
(function () {
  const base = new URL("./", document.currentScript ? document.currentScript.src : location.href).href
  const listeners = new Set()
  const statusListeners = new Set()
  let vm = null
  let starting = null
  let status = "off"
  let backlog = "" // everything printed so far, so a Terminal opened later sees the screen
  let size = { rows: 30, cols: 90 }

  const setStatus = (s, detail) => {
    status = s
    for (const fn of statusListeners) { try { fn(s, detail) } catch (_) {} }
  }
  const emit = (text) => {
    backlog = (backlog + text).slice(-64 * 1024)
    for (const fn of listeners) { try { fn(text) } catch (_) {} }
  }

  // Safari before 26 (WebKit 18.x) crashes in its top WebAssembly tier on
  // the emulator's JIT-generated code; there the emulator interprets
  // instead: about four times slower, but it runs.
  function oldSafari() {
    const ua = navigator.userAgent
    if (!/AppleWebKit/.test(ua) || /Chrome|CriOS|Firefox|FxiOS|Edg/.test(ua)) return false
    const m = ua.match(/Version\/(\d+)/)
    return !!m && Number(m[1]) < 26
  }

  async function boot({ memoryMb = 768, wisp = "wisps://wisp.mercurywork.shop/v86/" } = {}) {
    setStatus("loading")
    const { V86 } = await import(base + "v86/libv86.mjs")
    setStatus("booting")
    vm = new V86({
      wasm_path: base + "v86/v86.wasm",
      bios: { url: base + "v86/seabios.bin" },
      vga_bios: { url: base + "v86/vgabios.bin" },
      cdrom: { url: base + "alpine/alpine.iso", async: true },
      bzimage: { url: base + "alpine/vmlinuz-virt" },
      initrd: { url: base + "alpine/initramfs-virt" },
      cmdline: "modules=loop,squashfs,sd-mod,usb-storage console=ttyS0 quiet",
      memory_size: memoryMb * 1024 * 1024,
      vga_memory_size: 2 * 1024 * 1024,
      net_device: wisp ? { type: "virtio", relay_url: wisp } : undefined,
      disable_keyboard: true,
      disable_mouse: true,
      autostart: true,
      log_level: 0,
      disable_jit: oldSafari(),
    })

    // Log in as root, bring up the network and the package mirrors once,
    // then hand the console to the user.
    let seen = ""
    let stage = "boot"
    const setup = [
      "export TERM=xterm-256color; stty rows 30 cols 90 2>/dev/null; mount -o remount,size=85% / 2>/dev/null",
      "if ip link set eth0 up && udhcpc -i eth0 -q -n -t 10 >/dev/null 2>&1; then " +
        "printf 'https://dl-cdn.alpinelinux.org/alpine/v3.19/main\\nhttps://dl-cdn.alpinelinux.org/alpine/v3.19/community\\n' > /etc/apk/repositories; " +
        "echo MISTY_NET_\"\"OK; else echo MISTY_NET_\"\"FAILED; fi",
      "clear",
    ].join("\n")
    let pending = ""
    let flushTimer = null
    vm.add_listener("serial0-output-byte", (byte) => {
      const ch = String.fromCharCode(byte)
      if (stage !== "ready") {
        seen = (seen + ch).slice(-400)
        if (stage === "boot" && /login: $/.test(seen)) {
          stage = "login"
          vm.serial0_send("root\n")
        } else if (stage === "login" && /~# /.test(seen)) {
          stage = "setup"
          vm.serial0_send(setup + "\n")
        } else if (stage === "setup" && /MISTY_NET_(OK|FAILED)/.test(seen)) {
          stage = "ready"
          setStatus("ready", /MISTY_NET_OK/.test(seen) ? "online" : "offline")
        }
      }
      // Batch bytes into strings for the Terminal.
      pending += ch
      if (!flushTimer) flushTimer = setTimeout(() => { flushTimer = null; const t = pending; pending = ""; emit(t) }, 16)
    })
  }

  window.mistyLinux = {
    get status() { return status },
    get backlog() { return backlog },
    start(options) {
      if (!starting) starting = boot(options).catch((e) => { setStatus("failed", String(e && e.message || e)); starting = null; throw e })
      return starting
    },
    onData(fn) { listeners.add(fn); return () => listeners.delete(fn) },
    onStatus(fn) { statusListeners.add(fn); return () => statusListeners.delete(fn) },
    send(text) { if (vm) vm.serial0_send(text) },
    // A serial line has no window size, so programs learn it from stty.
    resize(rows, cols) { size = { rows, cols } },
    // Types a command at the shell prompt with the current window size.
    run(command) { if (vm) vm.serial0_send(`stty rows ${size.rows} cols ${size.cols}; ${command}\n`) },
  }
})()
