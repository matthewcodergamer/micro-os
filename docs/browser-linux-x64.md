# Browser Linux x86-64 runtime

MicroOS browser Linux target: boot a real x86-64 Linux guest locally in the browser and run the official OpenCode Linux x64 binary inside that guest.

## Pinned emulator

- Upstream: https://github.com/portlandhodl/v86_64
- Pinned revision: c394574477b57eadfc859f593b4aecb08fa37cb6
- License: BSD-2-Clause
- Capability: 64-bit long-mode CPU, Linux kernel/userspace boot, WebAssembly JIT, guest networking support.

This is a real full-machine emulator, not a minimal user-mode instruction emulator. It is selected because OpenCode ships Linux x86-64 builds.

## Required integration milestones

1. Build upstream WASM and JS artifacts reproducibly in CI and publish them with the MicroOS web bundle.
2. Boot a minimal x86-64 Linux guest locally in a dedicated MicroOS window.
3. Provide persistent virtual disk storage with import/export or IndexedDB-backed storage.
4. Provide an interactive serial/terminal console with desktop and mobile keyboard handling.
5. Enable guest outbound networking using the emulator's supported Wisp networking path.
6. Install and execute the official OpenCode Linux x64 release inside the guest.
7. Automate uname -m, OpenCode binary inspection, opencode --version, and a real local file-edit task.
8. Only after these checks pass, replace the simulated browser terminal's Linux-app fallback with the VM-backed runtime.

## Important

The emulator dependency alone does not make OpenCode operational. Until boot, networking, storage, terminal and OpenCode checks pass, the existing browser shell must continue to identify itself as simulated and must not advertise OpenCode as running.