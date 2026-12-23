// The virtual PC of Misty's browser Linux. The page and the CI job that saves
// its ready-to-use states must describe exactly the same machine: a state
// only resumes on the hardware (and disk) it was saved on.
//
// Its software lives on a read-only disk (tool/browser-linux/rootfs.sh) that
// is fetched in pieces as the guest reads it, with a RAM layer on top for
// changes. Programs therefore take memory only while they are in use.

/** The disk's pieces: its file names, in order, are in disk/disk.json. */
export const CHUNK = 512 * 1024

export function machine({ base, memoryMb, wisp, diskBytes }) {
  return {
    wasm_path: base + "v86/v86.wasm",
    bios: { url: base + "v86/seabios.bin" },
    vga_bios: { url: base + "v86/vgabios.bin" },
    // The emulator itself only reads the first sector (disk/first-0-512.bin);
    // everything after that goes through streamDisk.
    hda: { url: base + "disk/first.bin", async: true, use_parts: true, fixed_chunk_size: 512, size: diskBytes },
    memory_size: memoryMb * 1024 * 1024,
    vga_memory_size: 2 * 1024 * 1024,
    net_device: { type: "virtio", relay_url: wisp || "wisp://127.0.0.1:1/" },
    filesystem: {}, // the folder shared with Finder, tag host9p
    // ttyS0 and ttyS1 are two Terminals; ttyS2 is Misty's own line to the
    // guest. (Linux does not find the emulator's fourth port.)
    uart1: true,
    uart2: true,
    disable_keyboard: true,
    disable_mouse: true,
    disable_speaker: true,
    log_level: 0,
  }
}

/** What a cold boot needs on top; a resumed machine already has its kernel. */
export function bootKernel(base) {
  return {
    bzimage: { url: base + "boot/vmlinuz-virt" },
    initrd: { url: base + "boot/initramfs-virt" },
    // init_on_free: freed memory reads as zeros, which keeps a saved state
    // small and a resumed tab light.
    cmdline: "root=/dev/sda rootfstype=squashfs overlaytmpfs=yes modules=overlay,squashfs,sd-mod " +
      "console=ttyS0 quiet init_on_free=1 mitigations=off",
  }
}

/** Terminals the machine has, and the serial port Misty itself uses. */
export const TERMINALS = 2
export const CONTROL = 2
/** The Terminal OpenCode is already open in, on the machine saved with it. */
export const AGENT_TERMINAL = 1

/**
 * Serves the guest's disk from [read], which gives one CHUNK of it (the last
 * may be shorter) as a Uint8Array or a promise of one.
 */
export function streamDisk(vm, read) {
  const disk = vm.v86.cpu.devices.ide.primary.master.buffer
  disk.get = async (offset, length, done) => {
    const first = Math.floor(offset / CHUNK)
    const last = Math.floor((offset + length - 1) / CHUNK)
    if (first === last) {
      const chunk = await read(first)
      done(chunk.subarray(offset - first * CHUNK, offset - first * CHUNK + length))
      return
    }
    const data = new Uint8Array(length)
    await Promise.all(Array.from({ length: last - first + 1 }, async (_, i) => {
      const at = (first + i) * CHUNK
      const from = Math.max(offset, at)
      const chunk = await read(first + i)
      data.set(chunk.subarray(from - at, Math.min(offset + length - at, chunk.length)), from - offset)
    }))
    done(data)
  }
}

/**
 * How eagerly the emulator compiles the guest's code to WebAssembly. Its own
 * settings suit long computations; short commands and big programs such as
 * OpenCode spend more time compiling than running, and the compiled code is
 * most of what a tab holds. Compiling only what runs ten times as much, one
 * page of code at a time, started Python, Node and git up to three times
 * faster here and cut the compiled code to a sixth. Call it once the emulator
 * is ready.
 */
export function tune(vm) {
  const { cpu } = vm.v86
  cpu.set_jit_config(5, 2000 * 1000) // JIT_HOTNESS_THRESHOLD, was 200 000
  cpu.set_jit_config(3, 50) // MAX_EXTRA_BASIC_BLOCKS, was 250
  cpu.set_jit_config(1, 1) // MAX_PAGES, was 3
}

/**
 * Sets the clock, mixes in fresh randomness ([seed], hexadecimal: a saved
 * machine is a public file, and so is the random state inside it) and gets
 * the machine online; prints MISTY_NET_OK or _FAILED.
 */
export const online = (seed) =>
  `date -s @${Math.floor(Date.now() / 1000)} >/dev/null; echo ${seed} | misty-reseed; ` +
  "ip link set lo up; ip link set eth0 down; ip link set eth0 up; " +
  'if udhcpc -i eth0 -q -n -t 8 >/dev/null 2>&1; then echo MISTY_NET_""OK; else echo MISTY_NET_""FAILED; fi'

export function randomSeed() {
  return Array.from(crypto.getRandomValues(new Uint8Array(64)), (b) => b.toString(16).padStart(2, "0")).join("")
}

/**
 * Makes saving and resuming work for a 64-bit guest, and light enough for a
 * phone. Call it before saveMachine and before resumeMachine.
 *
 * Registers: the emulator's own state format predates its long mode. It
 * stores the low half of the descriptor-table addresses and none of the
 * 64-bit registers beside them (LSTAR, GS base, TSS base, CR3's high
 * half...), so a resumed 64-bit kernel triple-faults on its first interrupt.
 * They all live in one block of the emulator's memory
 * (src/rust/cpu/global_pointers.rs, 256..512), saved here as one more entry.
 *
 * Memory: the emulator would hold the guest's memory three times while it
 * resumes. Here it is kept out of the state, as the plain contents of the
 * pages that are not empty, and goes straight to its place in pieces.
 */
function extendState(vm) {
  const cpu = vm.v86.cpu
  if (cpu.mistyState) return cpu.mistyState
  const extra = cpu.mistyState = { memory: null, pages: null }
  const SLOT = 120
  const block = () => new Uint8Array(cpu.wasm_memory.buffer, 256, 256)
  const get = cpu.get_state.bind(cpu)
  const set = cpu.set_state.bind(cpu)
  const pack = cpu.pack_memory.bind(cpu)
  cpu.pack_memory = () => {
    const packed = pack()
    extra.memory = packed.packed_memory
    return { bitmap: packed.bitmap, packed_memory: new Uint8Array(0) }
  }
  cpu.unpack_memory = (bitmap) => {
    // A machine that never ran only has its BIOS in the first megabytes;
    // zeroing the rest would make the browser hold all of it.
    cpu.zero_memory(0, Math.min(cpu.memory_size[0], 4 << 20))
    extra.pages = []
    for (let page = 0; page < cpu.memory_size[0] / 4096; page++) if (bitmap.get(page)) extra.pages.push(page)
  }
  cpu.get_state = () => {
    const state = get()
    state[SLOT] = block().slice()
    return state
  }
  cpu.set_state = (state) => {
    set(state)
    if (!state[SLOT]) return
    block().set(state[SLOT])
    cpu.update_state_flags()
    cpu.full_clear_tlb()
    cpu.jit_clear_cache()
  }
  return extra
}

/** A stopped machine as { state, memory }: its devices, and its used pages. */
export async function saveMachine(vm) {
  const extra = extendState(vm)
  const state = new Uint8Array(await vm.save_state())
  return { state, memory: extra.memory }
}

/**
 * Resumes [state] on a machine that never ran. Its memory still has to be
 * written: pass it, in order and in pieces of any size, to the function this
 * returns, which gives the number of bytes still missing.
 */
export async function resumeMachine(vm, state) {
  const extra = extendState(vm)
  await vm.restore_state(state.buffer)
  const cpu = vm.v86.cpu
  const { pages } = extra
  let at = 0
  return (bytes) => {
    cpu.check_mem_views()
    for (let from = 0; from < bytes.length;) {
      if (at >= pages.length * 4096) throw new Error("This saved machine has too much memory")
      const within = at % 4096
      const piece = bytes.subarray(from, from + 4096 - within)
      cpu.mem8.set(piece, pages[Math.floor(at / 4096)] * 4096 + within)
      from += piece.length
      at += piece.length
    }
    return pages.length * 4096 - at
  }
}
