// The virtual PC of Misty's browser Linux. The page and the CI job that saves
// its ready-to-use state must describe exactly the same machine: a state only
// resumes on the hardware it was saved on.

export function machine({ base, memoryMb, wisp }) {
  return {
    wasm_path: base + "v86/v86.wasm",
    bios: { url: base + "v86/seabios.bin" },
    vga_bios: { url: base + "v86/vgabios.bin" },
    // The live ISO stays in the drive: kernel modules load from it on demand.
    cdrom: { url: base + "alpine/alpine.iso", async: true },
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
export function bootDisk(base) {
  return {
    bzimage: { url: base + "alpine/vmlinuz-virt" },
    initrd: { url: base + "alpine/initramfs-virt" },
    // init_on_free: freed memory reads as zeros, which keeps a saved state
    // small and a resumed tab light.
    cmdline: "modules=loop,squashfs,sd-mod,usb-storage console=ttyS0 quiet init_on_free=1",
  }
}

/** Terminals the machine has, and the serial port Misty itself uses. */
export const TERMINALS = 2
export const CONTROL = 2

export const SHARE = "modprobe -a 9p 9pnet_virtio; mkdir -p /root/Misty; " +
  "mount -t 9p -o trans=virtio,version=9p2000.L,cache=none,msize=131072 host9p /root/Misty; " +
  "for d in Desktop Documents Downloads Pictures Music Notes; do [ -e /root/$d ] || ln -s Misty/$d /root/$d; done"

export const REPOSITORIES = "printf 'https://dl-cdn.alpinelinux.org/alpine/v3.19/main\\n" +
  "https://dl-cdn.alpinelinux.org/alpine/v3.19/community\\n' > /etc/apk/repositories"

/**
 * Commands for the first login shell (on ttyS0) that turn it into the
 * Terminals and the control line. Short lines: a console takes 4095 bytes.
 */
export const TERMINAL_SETUP = [
  // Alpine's own log-in prompts on the other two ports.
  "sed -i '/ttyS[12]/d' /etc/inittab; kill -HUP 1; sleep 1; pkill -f 'getty.*ttyS[12]'",
  "hostname misty; echo misty > /etc/hostname",
  `cat > /root/.profile <<'END'
export TERM=xterm-256color LANG=C.UTF-8 PAGER=less EDITOR=nano
export PATH="$HOME/.opencode/bin:$HOME/.local/bin:/usr/local/bin:$PATH"
if [ -n "$BASH" ]; then
export PS1='\\[\\e[1;32m\\]root@misty\\[\\e[0m\\]:\\[\\e[1;34m\\]\\w\\[\\e[0m\\]\\$ '
else export PS1='root@misty:\\w# '; fi
alias ls='ls --color=auto' ll='ls -la'
END
cp /root/.profile /root/.bashrc`,
  // A login shell on a serial port, started again whenever it ends.
  `mkdir -p /usr/local/bin; cat > /usr/local/bin/misty-tty <<'END'
#!/bin/sh
cd /root/Misty 2>/dev/null || cd /root
stty sane 2>/dev/null
while :; do
printf '\\033[2J\\033[H'
if [ -x /bin/bash ]; then bash -l; else sh -l; fi
done
END
chmod +x /usr/local/bin/misty-tty`,
  // Starts OpenCode or Claude Code, installing it first when needed. It works
  // in ~/Misty/Projects, so what it builds shows up in Finder. Both are Bun
  // programs: Bun's top JIT tiers emit x86 code that the emulator must
  // translate again, and one real answer took 4m37s without them, 6m04s with.
  // Alpine 3.19's musl has no statx, which OpenCode's screen needs.
  `cat > /usr/local/bin/misty-agent <<'END'
#!/bin/sh
export BUN_JSC_useDFGJIT=0 BUN_JSC_useFTLJIT=0 USE_BUILTIN_RIPGREP=0
if ! command -v "$1" >/dev/null; then
echo "Installing $1..."
apk add -q bash curl libgcc libstdc++ ripgrep git
case "$1" in
opencode) apk add -q -u -X https://dl-cdn.alpinelinux.org/alpine/v3.22/main 'musl>=1.2.5'
curl -fsSL https://opencode.ai/install | bash -s -- --no-modify-path >/dev/null 2>&1 ;;
claude) curl -fsSL https://claude.ai/install.sh | bash ;;
esac
fi
mkdir -p ~/Misty/Projects; cd ~/Misty/Projects
clear
if [ "$1" = opencode ] && opencode --help 2>&1 | grep -q -- --standalone; then exec opencode --standalone; fi
exec "$1"
END
chmod +x /usr/local/bin/misty-agent`,
  "setsid -c misty-tty < /dev/ttyS1 > /dev/ttyS1 2>&1 &",
  `stty -F /dev/ttyS${CONTROL} -echo; setsid sh < /dev/ttyS${CONTROL} > /dev/ttyS${CONTROL} 2>&1 &`,
]
export const TAKE_TTYS0 = "stty echo; exec misty-tty"

/**
 * Sets the clock, turns on loopback (nothing on 127.0.0.1 works without it,
 * OpenCode's own server included) and gets the machine online; prints
 * MISTY_NET_OK or _FAILED.
 */
export const online = () =>
  `date -s @${Math.floor(Date.now() / 1000)} >/dev/null; ip link set lo up; ip link set eth0 down; ip link set eth0 up; ` +
  'if udhcpc -i eth0 -q -n -t 8 >/dev/null 2>&1; then echo MISTY_NET_""OK; else echo MISTY_NET_""FAILED; fi'

/**
 * Makes saved states work for a 64-bit guest. The emulator's own state format
 * predates its long mode: it stores the low half of the descriptor-table
 * addresses and none of the 64-bit registers beside them (LSTAR, GS base,
 * TSS base, CR3's high half...), so a resumed 64-bit kernel triple-faults on
 * its first interrupt. They all live in one block of the emulator's memory
 * (src/rust/cpu/global_pointers.rs, 256..512), saved here as one more entry.
 * Call it before save_state and before restore_state.
 */
export function saveLongMode(vm) {
  const cpu = vm.v86.cpu
  if (cpu.mistyLongMode) return
  cpu.mistyLongMode = true
  const SLOT = 120
  const block = () => new Uint8Array(cpu.wasm_memory.buffer, 256, 256)
  const get = cpu.get_state.bind(cpu)
  const set = cpu.set_state.bind(cpu)
  cpu.get_state = () => {
    const state = get()
    state[SLOT] = block().slice()
    return state
  }
  // Restoring first writes zeros over all of the guest's memory, which makes
  // the browser hold all of it. A machine that never ran only has its BIOS in
  // the first megabytes, and the rest is still untouched.
  const zero = cpu.zero_memory
  const fresh = !vm.is_running()
  cpu.set_state = (state) => {
    if (fresh) cpu.zero_memory = (address, size) => zero(address, Math.min(size, 4 << 20))
    try { set(state) } finally { cpu.zero_memory = zero }
    if (!state[SLOT]) return
    block().set(state[SLOT])
    cpu.update_state_flags()
    cpu.full_clear_tlb()
    cpu.jit_clear_cache()
  }
}
