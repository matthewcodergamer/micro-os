---
name: misty-environment
description: Use when installing software, running servers, browsers or heavy builds, or touching files on the phone inside Misty OS (Ubuntu in PRoot on Android).
license: MIT
---

# Working inside Misty OS

- **What it is**: Ubuntu running in PRoot inside an Android app. There is no systemd, no real root, no kernel modules and no hardware GPU access. `sudo` is not needed: you are already root inside the guest.
- **Phone storage**: the phone's shared storage is at `/mnt/android` (Downloads, DCIM, Documents).
- **Home**: projects usually live in `/root/Projects`.
- **Installing**: `apt-get install -y <pkg>` works; prefer `--no-install-recommends` to save space. Node tools: `npm i -g <pkg>`. Python: use a venv (`python3 -m venv .venv`).
- **Memory**: the phone may have only 2-4 GB of RAM shared with Android. Run one heavy build at a time, use `-j2` at most, and for Node set `NODE_OPTIONS=--max-old-space-size=1024` if a build runs out of memory. Close the browser during big builds.
- **Servers**: bind dev servers to `127.0.0.1` and open them in the Misty browser (Chromium). There are no service managers; run servers in a separate Terminal tab or with `nohup ... &`.
- **Browser automation**: the Playwright MCP server in OpenCode drives headless Chromium.
- **Long jobs**: wrap with `timeout`, print progress, and check exit codes.
- **Android may stop background processes** when the phone is low on memory; if a long command dies unexpectedly, rerun it in the foreground.
