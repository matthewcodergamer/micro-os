# Misty OS on iPhone 11 — plan

Status: proposal, December 2026. Target device: iPhone 11 (A13, 4 GB RAM,
828×1792, iOS 27.2.1).

## Bottom line

The iPhone can run the **Misty OS shell** today — the repository already builds
an unsigned iOS IPA of the Flutter UI. It **cannot** run the bundled Ubuntu
guest: iOS forbids `fork`/`exec` of shipped binaries, and PRoot needs `ptrace`.
There is no jailbreak for the A13 on current iOS.

So "Misty OS on iPhone" means one of:

1. **Remote Linux + the existing iOS shell** — recommended. The UI stays
   native on the iPhone; Ubuntu runs on a Linux host or cloud VM and is
   streamed into the Desktop window. This is the only path that keeps the full
   Linux desktop, the existing UI and App Store legality.
2. **Self-contained WASM Linux PWA** — everything in Safari, no server, but
   slow and memory-limited on a phone.
3. **UTM SE** — a separate Linux VM app; not integrated with Misty OS.

## What already exists

- `.github/workflows/build-ios.yml` builds the Flutter shell on a macOS
  runner, packages an unsigned `MistyOS.ipa` and attaches it to a prerelease.
- `tool/bootstrap_ios.sh` already sets the iOS local-network permission and
  ATS exception for a LAN noVNC host.
- `LinuxRuntime.init()` on iOS deliberately stops with: *"The bundled Linux
  guest requires Android. On iOS the same UI runs against a remote host
  instead."*
- The shell, window manager, Files, Terminal UI, Settings and Control Center
  are pure Flutter and portable.
- `flutter_secure_storage` is already a dependency, so host credentials can go
  into the iOS Keychain.

The missing piece is the remote runtime and its settings/connection UI.

## Why the local guest cannot be ported

| Requirement | iOS |
| --- | --- |
| Execute an Ubuntu `arm64` ELF from the app bundle | Forbidden; only Apple-signed code may execute |
| `ptrace` (PRoot's syscall interception) | Not available to App Store apps |
| `forkpty` + local shell | No unsigned shell binary to run |
| JIT for an emulator | No JIT entitlement for normal apps |
| Background daemon | Suspended shortly after backgrounding |

UTM SE is the App Store precedent: it runs Linux only through a **slow
interpreter** (no JIT). It is fine for retro systems, not a daily Ubuntu
desktop.

## Options

| Path | Where Linux runs | Pros | Cons | MVP effort |
| --- | --- | --- | --- | --- |
| **A. Remote Linux + iOS shell** | User's PC/server or cloud VM | Full Ubuntu, fast, App Store-safe, reuses the shell | Needs a host and network; some latency | 2–4 weeks |
| B. Hosted Misty Cloud | Per-user containers | No user server; scalable | Backend, auth, billing, ops | 2–3 months |
| C. WASM Linux PWA | Safari on the iPhone | Offline, no App Store | Slow, Safari memory cap, battery | 2–3 months, high risk |
| D. UTM SE | UTM SE VM | No code from us | Not integrated; slow | days to try, not a product |
| E. Jailbreak | — | — | No A13 jailbreak on iOS 27 | not viable |

## Recommended path A

### Host

Any always-on Linux box works: a home PC, mini PC, Raspberry Pi 5, or a small
cloud VM (2 vCPU / 4 GB is enough for Xfce + a browser).

**Zero-cost option:** use the Samsung A05 that already runs Misty OS as the
host. The A05 is ARM64 and already has the Ubuntu guest, so no emulation is
involved. Expose its websockify port on a Tailscale interface, join the
iPhone 11 to the same tailnet, and point the iOS shell at the A05. The trade
off is battery drain and the A05's 4–6 GB of RAM; it is ideal for a demo, not
for all-day use.

```
Ubuntu 24.04
  Xvfb / Xfce (or openbox)
  x11vnc            # framebuffer
  websockify        # WebSocket bridge
  noVNC             # browser client
  openssh-server    # terminal + files
  tailscale         # private network, no public ports
```

Tailscale (WireGuard) is the recommended transport: the iPhone and the host
join the same private tailnet, so VNC/SSH are never exposed to the internet.
A public VPS instead needs a firewall, TLS and fail2ban.

### App changes

1. Add `RemoteRuntime` behind the same surface the UI already uses
   (`status`, `init`, `startX11`, `run`, `hostPathForGuest`, `stop`). Select it
   on iOS; keep `LinuxRuntime` on Android.
2. Settings → Linux: host, SSH port, username, key/password, VNC URL, "Test
   connection". Store secrets in the Keychain.
3. Desktop window: point the existing noVNC WebView at the host instead of
   `127.0.0.1`. The shell already renders the X11 desktop through noVNC, so
   the widget and input mapping can be reused.
4. Terminal: SSH (`dartssh2`) instead of the local PTY.
5. Files: SFTP over the same SSH connection; the Files UI stays unchanged.
6. Audio: not carried by VNC. Add WebRTC/PulseAudio later; ship the MVP
   without remote audio.
7. Clipboard: use the noVNC clipboard channel first; add a dedicated sync
   later.
8. Reconnect: the remote session survives app suspension; on foreground,
   reconnect the WebView/SSH and restore the window state.

### Signing and install

| Route | Cost | Re-sign | Notes |
| --- | --- | --- | --- |
| AltStore / SideStore + free Apple ID | free | every 7 days | needs a computer on the same Wi-Fi for refresh |
| Paid Apple Developer + AltStore/Sideloadly | $99/year | yearly | simplest for daily use |
| TestFlight (paid account) | $99/year | build expires after 90 days | internal testers do not need App Store review |
| App Store | $99/year | — | remote-desktop apps are allowed; review takes time |

The CI IPA is unsigned. AltStore/SideStore/Sideloadly re-sign it with the
user's Apple ID; Xcode's Devices window also accepts the raw `Runner.app`.

If there is no Mac or PC at all, the practical route is a **paid Apple
Developer account + a cloud Mac CI** (Codemagic or Xcode Cloud) that signs the
build and sends it to TestFlight. AltStore/SideStore still need a computer for
the first pairing/install, even though refreshes can happen over Wi-Fi.

## Phases

| Phase | Deliverable | Time |
| --- | --- | --- |
| 0 | Install the current unsigned IPA on the iPhone 11; confirm shell, gestures, Control Center | 1 evening |
| 1 | Provision the Linux host (Xfce + noVNC + SSH + Tailscale); open it in Safari on the iPhone | 1 day |
| 2 | `RemoteRuntime` + Settings + noVNC Desktop + SSH terminal in the app | 1–2 weeks |
| 3 | SFTP Files, clipboard, reconnect/error states, A13 performance pass | 1 week |
| 4 | Hosted multi-user backend, remote audio/WebRTC, TestFlight/App Store | 4–8 weeks |

## iPhone 11 performance notes

- Keep the remote framebuffer at **1280×720 or 1600×900**, 30 fps, JPEG
  quality ~6. The A13 decodes this comfortably; 4K will heat the phone.
- The shell's mobile layout already targets 414×896 pt; no new layout work is
  needed for the iPhone 11.
- iOS suspends the app in the background; the Linux session must live on the
  host, not in the app.
- Use `NSAllowsLocalNetworking` for a LAN host (already set); Tailscale uses
  the VPN interface and needs no ATS exception.

## Security checklist

- Never expose VNC (5900) or SSH (22) directly to the internet.
- Prefer Tailscale/WireGuard, or an SSH tunnel.
- VNC password + SSH key; TLS for websockify if it leaves localhost.
- Store host credentials in the iOS Keychain, not in `SharedPreferences`.
- Treat the remote host as the trust boundary: the iPhone is a thin client.

## Decision needed

1. **Host:** do you have an always-on Linux machine (PC, mini PC, Raspberry
   Pi), or should this use a cloud VM?
2. **Distribution:** free AltStore (7-day re-sign) or paid developer/TestFlight?
3. **If no host:** choose the WASM PWA path, accepting much lower performance.

## Fastest way to see it working

1. Download the newest `MistyOS-ios` artifact (or the `ipa-*` prerelease) and
   install it with AltStore/SideStore.
2. On a Linux machine, run Xfce + x11vnc + websockify + noVNC and join it to
   Tailscale.
3. Open the noVNC URL in Safari on the iPhone 11. If that feels usable, the
   app work in Phase 2 is mostly plumbing the same URL into the Desktop
   window.
