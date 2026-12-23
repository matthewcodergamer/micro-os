# The Linux in the browser edition

Misty's browser edition runs a real x86-64 Linux inside the tab: Alpine 3.19 on an emulated PC, with git, Python, Node, ripgrep and the official OpenCode for Linux.

## Parts

| What | Where |
| --- | --- |
| The emulator (x86-64 to WebAssembly), a pinned submodule | `third_party/v86_64` ([portlandhodl/v86_64](https://github.com/portlandhodl/v86_64), BSD-2-Clause) |
| The virtual PC, resuming, streaming its disk, compile settings | `web/linux/machine.mjs` |
| The page's side: downloads, cache, Terminals, shared folder | `web/linux/misty-linux.js` (`window.mistyLinux`) |
| Misty's side | `lib/web/linux_vm_web.dart`, `linux_share.dart`, `web_shell.dart` |
| What is installed | `tool/browser-linux/rootfs.sh`, `tool/browser-linux/rootfs/` |
| Building the disk and the saved machines | `make_disk.sh`, `split_disk.mjs`, `make_state.mjs` (run by the *Web edition* workflow) |

## How it starts

1. CI installs the software into one read-only disk image, split into gzipped 512 KB pieces that are named after their contents.
2. CI boots that disk on the emulator and saves three running machines: `state` (a shell), `state-opencode` (OpenCode is open in the second Terminal and idle) and `state-claude` (more memory).
3. The page downloads a saved machine in 4 MB parts, writes its memory straight to its place and runs it. Disk pieces are fetched when the guest first reads them. Both stay in the browser's cache.
4. Before anything else runs, the guest gets the time, fresh randomness (a saved machine is a public file, and so is the random state in it) and the network.

Without a saved machine the page boots the disk itself, which takes minutes on a phone.

## Limits

- **Memory** decides whether a phone keeps the tab. The software stays on the disk, so a shell uses about 25 MB of the guest's 512 MB and OpenCode about 300 MB; the rest is code the emulator compiled (`tune` in `machine.mjs`).
- **Speed**: there is no hardware help for x86 on a phone, so programs run many times slower. Safari before 26 crashes on the emulator's compiled code, so there it only interprets, about four times slower again.
- **Internet** goes through a public Wisp proxy (TCP over a WebSocket). TLS stays end to end inside the guest.
- **Files**: only `~/Misty` is kept. Programs installed with `apk add` are gone when the tab closes.

## Trying changes

A push to a `claude/**` branch that touches the disk also builds it alone (*Browser Linux disk* workflow) and publishes it to the `ci/linux-disk` branch. `make_state.mjs` runs on Node, without a browser.
