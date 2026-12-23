#!/usr/bin/env bash
# =============================================================================
# MicroOS first-boot provisioning.
#
# Runs INSIDE the proot guest as fake root (uid 0 mapped), on Ubuntu 24.04 arm64.
# It is idempotent and every step is best-effort: a failed package must not
# leave the user with an unusable shell.
#
# Progress is reported to the Flutter UI with "[stage] ..." and "[progress] N"
# lines on stdout, which LinuxRuntime parses.
# =============================================================================
set -uo pipefail

# Use a writable, private temp directory inside the proot guest.
export TMPDIR=/tmp
mkdir -p /tmp
chmod 1777 /tmp
export DEBIAN_FRONTEND=noninteractive
export HOME=/root
export LANG=en_US.UTF-8
export LC_ALL=en_US.UTF-8
export PATH="/root/.opencode/bin:/root/.local/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"

log()  { printf '[microos] %s\n' "$*"; }
warn() { printf '[microos] WARN: %s\n' "$*"; }

# stage <percent> <text>  |  stage <text>
stage() {
  if [[ "${1:-}" =~ ^[0-9]+$ ]]; then
    printf '[progress] %s\n[stage] %s\n' "$1" "${2:-}"
  else
    printf '[stage] %s\n' "${1:-}"
  fi
}

mkdir -p /root/.microos /root/projects /root/.local/bin /root/.config /mnt/android/Download
ln -sfn /mnt/android/Download /root/Downloads

# Android shared storage is commonly mounted noexec. Copy a requested download
# into the guest's executable /tmp before running it, while keeping its working
# directory beside the original download for relative file access.
cat > /usr/local/bin/microos-run <<'MICROOS_RUN'
#!/usr/bin/env bash
set -euo pipefail
if [ "$#" -lt 1 ]; then
  echo "Usage: microos-run ~/Downloads/script.sh [arguments...]" >&2
  exit 2
fi
SOURCE="$(realpath -e -- "$1")"
case "$SOURCE" in
  /mnt/android/Download/*) ;;
  *) echo "microos-run only executes files from /mnt/android/Download" >&2; exit 2 ;;
esac
if [ ! -f "$SOURCE" ]; then
  echo "Not a regular file: $SOURCE" >&2
  exit 2
fi
shift
WORK="$(mktemp -d /tmp/microos-run.XXXXXX)"
trap 'rm -rf "$WORK"' EXIT
TARGET="$WORK/$(basename "$SOURCE")"
cp -- "$SOURCE" "$TARGET"
chmod 700 "$TARGET"
cd "$(dirname "$SOURCE")"
case "$SOURCE" in
  *.sh) bash "$TARGET" "$@" ;;
  *.py) python3 "$TARGET" "$@" ;;
  *.js|*.mjs|*.cjs) node "$TARGET" "$@" ;;
  *) "$TARGET" "$@" ;;
esac
MICROOS_RUN
chmod 755 /usr/local/bin/microos-run

# -----------------------------------------------------------------------------
# 0. Sanity: are we really inside the guest?
# -----------------------------------------------------------------------------
if [ ! -f /etc/os-release ]; then
  echo "!! setup.sh must run inside the Linux rootfs" >&2
  exit 1
fi

# Android has no resolv.conf inside the rootfs; without this apt cannot resolve.
printf 'nameserver 8.8.8.8\nnameserver 1.1.1.1\n' > /etc/resolv.conf

# Do not let package postinst scripts try to start services (there is no init).
printf '#!/bin/sh\nexit 101\n' > /usr/sbin/policy-rc.d
chmod 755 /usr/sbin/policy-rc.d

# -----------------------------------------------------------------------------
# 1. APT sources
# -----------------------------------------------------------------------------
stage 60 "Configuring APT"
cat > /etc/apt/sources.list <<'EOF'
deb http://ports.ubuntu.com/ubuntu-ports noble main universe restricted multiverse
deb http://ports.ubuntu.com/ubuntu-ports noble-updates main universe restricted multiverse
deb http://ports.ubuntu.com/ubuntu-ports noble-security main universe restricted multiverse
EOF
# Ubuntu 24.04 base images ship deb822 sources; drop them to avoid duplicates.
rm -f /etc/apt/sources.list.d/ubuntu.sources

log "apt-get update"
apt_updated=0
for attempt in 1 2 3; do
  log "apt-get update attempt $attempt/3"
  if apt-get update -y; then apt_updated=1; break; fi
  warn "apt update attempt $attempt failed; retrying after network delay"
  sleep $((attempt * 4))
done
[ "$apt_updated" -eq 1 ] || warn "apt update failed after retries (offline?)"

APT_OPTS=(-y --no-install-recommends -o Dpkg::Options::="--force-confold")

# -----------------------------------------------------------------------------
# 2. Core toolchain
# -----------------------------------------------------------------------------
stage 63 "Installing core toolchain"
apt-get install "${APT_OPTS[@]}" \
  ca-certificates curl wget gnupg apt-utils locales \
  git git-lfs openssh-client \
  build-essential pkg-config make cmake openjdk-21-jdk-headless \
  python3 python3-pip python3-venv python3-dev \
  unzip zip xz-utils tar less nano vim-tiny \
  procps file jq tmux sudo \
  || warn "some core packages failed to install"

# Generate the UTF-8 locale explicitly; merely exporting LANG does not create it.
if [ -f /etc/locale.gen ]; then
  sed -i 's/^# *en_US.UTF-8 UTF-8/en_US.UTF-8 UTF-8/' /etc/locale.gen
  locale-gen en_US.UTF-8 || warn "could not generate en_US.UTF-8 locale"
fi

# -----------------------------------------------------------------------------
# 3. Node.js + Rust + GitHub CLI
#    Ubuntu 24.04 ships node 18 / rust 1.75, which is enough for most work.
#    Node 20+ is installed from NodeSource when the network allows it.
# -----------------------------------------------------------------------------
stage 70 "Installing Node.js, Rust and GitHub CLI"
apt-get install "${APT_OPTS[@]}" nodejs npm rustc cargo gh || warn "node/rust/gh install had errors"

if ! node --version 2>/dev/null | grep -qE 'v(2[0-9])'; then
  log "upgrading Node.js to 20 via NodeSource"
  if curl -fsSL --max-time 60 https://deb.nodesource.com/setup_20.x -o /tmp/nodesource.sh; then
    bash /tmp/nodesource.sh || warn "nodesource setup failed"
    apt-get install "${APT_OPTS[@]}" nodejs || warn "nodejs upgrade failed"
  else
    warn "could not reach deb.nodesource.com, keeping distro Node"
  fi
fi
command -v npm >/dev/null && npm config set fund false --global 2>/dev/null

# -----------------------------------------------------------------------------
# 4. Native X11 stack + window manager
#    The Android app talks to Xvfb through MicroOS's own MIT-licensed bridge
#    (tool/x11_bridge.c). There is no VNC server or browser-based client.
# -----------------------------------------------------------------------------
stage 76 "Installing native X11"
apt-get install "${APT_OPTS[@]}" \
  xvfb openbox xterm x11-utils x11-xserver-utils xauth dbus-x11 xdotool \
  libx11-dev libxtst-dev libxdamage-dev libxfixes-dev libjpeg-turbo8-dev \
  pulseaudio pulseaudio-utils libasound2-plugins \
  libgl1-mesa-dri mesa-utils \
  fonts-dejavu-core fonts-liberation \
  || warn "some X11/audio packages failed to install"

stage 78 "Building native X11 and audio bridges"
if [ -f /root/.microos/x11_bridge.c ]; then
  if gcc -O2 -Wall -Wextra \
      -o /usr/local/bin/microos-xbridge /root/.microos/x11_bridge.c \
      -lX11 -lXtst -lXdamage -lXfixes -ljpeg; then
    chmod 755 /usr/local/bin/microos-xbridge
    log "native X11 bridge compiled (JPEG fast path)"
  else
    warn "native X11 bridge compilation failed; the desktop will not start"
  fi
else
  warn "native X11 bridge source is missing from /root/.microos"
fi
if [ -f /root/.microos/audio_bridge.c ]; then
  if gcc -O2 -Wall -Wextra \
      -o /usr/local/bin/microos-audio /root/.microos/audio_bridge.c; then
    chmod 755 /usr/local/bin/microos-audio
    log "native audio bridge compiled"
  else
    warn "native audio bridge compilation failed; desktop audio is unavailable"
  fi
else
  warn "native audio bridge source is missing from /root/.microos"
fi

# PulseAudio writes the complete mixed desktop signal into a FIFO. The audio
# bridge mirrors that FIFO to Android at 48 kHz stereo s16le, so apps do not
# resample on the phone and YouTube/VLC/Firefox all share one low-latency path.
stage 79 "Configuring low-latency desktop audio"
mkdir -p /etc/pulse
cat > /etc/pulse/microos.pa <<'PULSE'
load-module module-native-protocol-unix socket=/tmp/microos-pulse.sock auth-anonymous=1
# Paced by the clock. Without it the sink renders as fast as the pipe drains:
# sound ran up to twice too fast into every buffer on the way to the speaker,
# which plays seconds behind the picture (or races when nobody listens).
load-module module-pipe-sink sink_name=microos file=/tmp/microos-audio.pcm format=s16le rate=48000 channels=2 use_system_clock_for_timing=yes
set-default-sink microos
# No program playing: stop rendering silence, which would keep a phone awake.
load-module module-suspend-on-idle timeout=5
PULSE
cat > /etc/pulse/client.conf <<'PULSECLIENT'
default-server = unix:/tmp/microos-pulse.sock
autospawn = no
PULSECLIENT

# macOS-inspired X11 pointer theme (WhiteSur Cursors, upstream GPL-3.0).
# This affects X11 applications in the desktop; it does not change the
# Android host pointer, which Misty draws on the native X11 surface.
stage 80 "Installing WhiteSur X11 cursor theme"
apt-get install "${APT_OPTS[@]}" git x11-xserver-utils || warn "cursor prerequisites failed"
if [ ! -d /usr/share/icons/WhiteSur-cursors/cursors ]; then
  rm -rf /tmp/WhiteSur-cursors
  if git clone --depth 1 https://github.com/vinceliuice/WhiteSur-cursors.git /tmp/WhiteSur-cursors; then
    if [ -d /tmp/WhiteSur-cursors/dist/cursors ]; then
      install -d /usr/share/icons/WhiteSur-cursors
      cp -a /tmp/WhiteSur-cursors/dist/. /usr/share/icons/WhiteSur-cursors/
      [ -f /tmp/WhiteSur-cursors/LICENSE ] && install -m 644 /tmp/WhiteSur-cursors/LICENSE /usr/share/icons/WhiteSur-cursors/LICENSE
      log "WhiteSur cursor assets installed"
    else
      warn "WhiteSur upstream checkout has no compiled dist/cursors; retaining default cursor"
    fi
  else
    warn "WhiteSur cursor download failed; retaining default cursor"
  fi
fi
if [ -d /usr/share/icons/WhiteSur-cursors/cursors ]; then
  mkdir -p /root/.icons/default
  cat > /root/.icons/default/index.theme <<'CURSOR'
[Icon Theme]
Inherits=WhiteSur-cursors
CURSOR
  cat > /root/.Xresources <<'XRES'
Xcursor.theme: WhiteSur-cursors
Xcursor.size: 24
XRES
fi
rm -rf /tmp/WhiteSur-cursors

# -----------------------------------------------------------------------------
# 5. Browser
# Chromium is pre-baked as a native ARM64 .deb; do not use Ubuntu Snap.
stage 84 "Preparing Chromium desktop browser"
apt-get install "${APT_OPTS[@]}" passwd util-linux || warn "browser user tools unavailable"
if ! id microos-browser >/dev/null 2>&1; then
  useradd --system --create-home --home-dir /home/microos-browser --shell /usr/sbin/nologin microos-browser || warn "browser user creation failed"
fi

# PRoot has no user namespaces, so Chromium must run with --no-sandbox and
# --disable-gpu-sandbox. Without this policy it shows "You are using an
# unsupported command-line flag" on every launch.
mkdir -p /etc/chromium/policies/managed
cat > /etc/chromium/policies/managed/misty-os.json <<'CHROMIUM_POLICY'
{
  "CommandLineFlagSecurityWarningsEnabled": false
}
CHROMIUM_POLICY
chmod 644 /etc/chromium/policies/managed/misty-os.json

cat > /usr/local/bin/start-browser.sh <<'BROWSER'
#!/usr/bin/env bash
set -euo pipefail
export DISPLAY="${DISPLAY:-:0}"
export PULSE_SERVER="${PULSE_SERVER:-unix:/tmp/microos-pulse.sock}"
BROWSER_HOME=/home/microos-browser
# What the app shows while Chrome opens: "starting", "window" (mapped, still
# blank), "ready" (painted), or "exit CODE". On a slow phone the blank window
# can last many seconds, and it used to be uncovered as a black screen.
STATE_FILE=/tmp/.microos/browser.state
mkdir -p /tmp/.microos
report() { printf '%s\n' "$*" >"$STATE_FILE.new" 2>/dev/null && mv -f "$STATE_FILE.new" "$STATE_FILE" 2>/dev/null || true; }
# True when PID is a Chromium *browser* process (not one of its helpers).
# Chromium rewrites its command line into one space-separated string, and
# under PRoot /proc/PID/exe names the loader, so look at the words. The old
# check compared the whole string with "*/chromium" and never matched: every
# tap on Chrome dropped the running browser's profile lock and started another
# complete browser beside it.
is_browser_process() {
  local line
  line="$(tr '\0' ' ' <"/proc/$1/cmdline" 2>/dev/null)" || return 1
  case "${line%% *}" in */chromium|*/chrome) ;; *) return 1 ;; esac
  case "$line" in *' --type='*) return 1 ;; esac
  return 0
}
# The launcher that owns the running browser. It lives exactly as long as the
# browser does, and it is on record before Chromium itself has started, so two
# quick taps cannot start two browsers either.
OWNER_FILE=/tmp/.microos/browser.pid
OWNER="$(cat "$OWNER_FILE" 2>/dev/null || true)"
OWNER_ALIVE=0
if [ -n "$OWNER" ] && [ "$OWNER" != "$$" ] && tr '\0' ' ' <"/proc/$OWNER/cmdline" 2>/dev/null | grep -q start-browser; then
  OWNER_ALIVE=1
fi
[ "$OWNER_ALIVE" = 1 ] || { printf '%s\n' "$$" >"$OWNER_FILE"; report starting; }
# There is no D-Bus in the guest. Without an address every Chromium start
# tries to auto-launch one through X11 and waits for it to fail.
export DBUS_SESSION_BUS_ADDRESS="${DBUS_SESSION_BUS_ADDRESS:-unix:path=/nonexistent}"
CHROMIUM_BIN="$(command -v chromium || command -v chromium-browser || true)"
if [ -z "$CHROMIUM_BIN" ]; then report "exit 127"; echo "[microos] Chromium .deb is not installed" >&2; exit 127; fi
install -d -o microos-browser -g microos-browser -m 700 "$BROWSER_HOME" "$BROWSER_HOME/.config/chromium" "$BROWSER_HOME/.config/chromium/Default" "$BROWSER_HOME/.cache"
CHROMIUM_PREFS="$BROWSER_HOME/.config/chromium/Default/Preferences"
# Chromium refuses to start when its profile lock names another computer
# ("The profile appears to be in use by another Chromium process on another
# computer"). A lock left by the image build, or by a browser killed before the
# device hostname changed, would block the browser for good, so drop a lock
# whose owner is gone. A lock whose process is still alive is always kept:
# deleting it lets a second browser take over the profile, which is how four
# Chromium instances ended up running at once.
CHROMIUM_LOCK="$BROWSER_HOME/.config/chromium/SingletonLock"
if [ -L "$CHROMIUM_LOCK" ]; then
  LOCK_TARGET="$(readlink "$CHROMIUM_LOCK" 2>/dev/null || true)"
  LOCK_PID="${LOCK_TARGET##*-}"
  LOCK_ALIVE=0
  case "$LOCK_PID" in
    ''|*[!0-9]*) ;;
    *)
      if [ "$OWNER_ALIVE" = 1 ] || is_browser_process "$LOCK_PID"; then LOCK_ALIVE=1; fi
      ;;
  esac
  if [ "$LOCK_ALIVE" = 0 ]; then
    rm -f "$CHROMIUM_LOCK" "$BROWSER_HOME/.config/chromium/SingletonCookie" \
      "$BROWSER_HOME/.config/chromium/SingletonSocket"
  fi
fi
# Python takes over a second to start on a slow phone, so the preferences are
# only rewritten when something in them needs to change.
# A running browser owns the file: never write under it.
if [ "$OWNER_ALIVE" = 0 ] && ! { [ -s "$CHROMIUM_PREFS" ] && [ -e "$BROWSER_HOME/.config/chromium/.microos-github-pinned" ] \
    && grep -q '"exit_type":"Normal"' "$CHROMIUM_PREFS" \
    && grep -q '"default_directory":"/mnt/android/Download"' "$CHROMIUM_PREFS"; }; then
python3 - "$CHROMIUM_PREFS" <<'CHROMIUM_PREFS'
import json
import os
import sys

path = sys.argv[1]
try:
    with open(path, encoding="utf-8") as source:
        preferences = json.load(source)
except FileNotFoundError:
    preferences = {}
if not isinstance(preferences, dict):
    preferences = {}
bookmark_bar = preferences.setdefault("bookmark_bar", {})
browser = preferences.setdefault("browser", {})
download = preferences.setdefault("download", {})
changed = False
if "show_on_all_tabs" not in bookmark_bar:
    bookmark_bar["show_on_all_tabs"] = True
    changed = True
if "show_home_button" not in browser:
    browser["show_home_button"] = True
    changed = True
if download.get("default_directory") != "/mnt/android/Download":
    download["default_directory"] = "/mnt/android/Download"
    changed = True
if download.get("prompt_for_download", True):
    download["prompt_for_download"] = False
    changed = True
# A browser killed by Android (or by the X session restarting) leaves
# exit_type=Crashed behind. Chromium then offers "Restore pages?" and rebuilds
# the previous session before showing the window. Treat every start as clean:
# the tab the user asked for is opened by the command line below.
profile = preferences.get("profile")
if not isinstance(profile, dict):
    profile = {}
    preferences["profile"] = profile
if profile.get("exit_type") != "Normal":
    profile["exit_type"] = "Normal"
    changed = True
if profile.get("exited_cleanly") is not True:
    profile["exited_cleanly"] = True
    changed = True
# Pin Misty's GitHub extension to the toolbar once. The marker file keeps a
# later unpin by the user from being undone on the next launch.
GITHUB_EXTENSION_ID = "iogkkjipmobamlkpickilakgeniaofcj"
pin_marker = os.path.join(os.path.dirname(os.path.dirname(path)), ".microos-github-pinned")
if os.path.isfile("/usr/local/share/microos/extensions/github/manifest.json") and not os.path.exists(pin_marker):
    extensions = preferences.setdefault("extensions", {})
    pinned = extensions.get("pinned_extensions")
    if not isinstance(pinned, list):
        pinned = []
    if GITHUB_EXTENSION_ID not in pinned:
        pinned.append(GITHUB_EXTENSION_ID)
    extensions["pinned_extensions"] = pinned
    changed = True
    open(pin_marker, "w").close()
if changed or not os.path.exists(path):
    temporary = path + ".microos-tmp"
    with open(temporary, "w", encoding="utf-8") as target:
        json.dump(preferences, target, separators=(",", ":"))
    os.replace(temporary, path)
CHROMIUM_PREFS
fi
chown microos-browser:microos-browser "$CHROMIUM_PREFS"
chown microos-browser:microos-browser "$BROWSER_HOME/.config/chromium/.microos-github-pinned" 2>/dev/null || true

# Seed a useful native Chromium bookmarks bar once. Never replace a user's
# existing Bookmarks database after their first browser launch.
BOOKMARKS_FILE="$BROWSER_HOME/.config/chromium/Default/Bookmarks"
if [ ! -s "$BOOKMARKS_FILE" ]; then
  cat > "$BOOKMARKS_FILE" <<'BOOKMARKS'
{
  "checksum": "",
  "roots": {
    "bookmark_bar": {
      "children": [
        {"date_added":"13370000000000000","id":"4","name":"Google","type":"url","url":"https://www.google.com/"},
        {"date_added":"13370000000000000","id":"5","name":"YouTube","type":"url","url":"https://www.youtube.com/"},
        {"date_added":"13370000000000000","id":"6","name":"GitHub","type":"url","url":"https://github.com/"}
      ],
      "date_modified": "0",
      "id": "1",
      "name": "Bookmarks bar",
      "type": "folder"
    },
    "other": {"children":[],"date_modified":"0","id":"2","name":"Other bookmarks","type":"folder"},
    "synced": {"children":[],"date_modified":"0","id":"3","name":"Mobile bookmarks","type":"folder"}
  },
  "version": 1
}
BOOKMARKS
  chown microos-browser:microos-browser "$BOOKMARKS_FILE"
fi

# Ensure the shared X11 session has only one browser engine at a time.
# pkill -u cannot be used here: PRoot maps the guest user to an Android UID,
# so the name lookup never matches the real Chromium processes.
if pgrep -x firefox >/dev/null 2>&1; then
  pkill -x firefox 2>/dev/null || true
  pkill -f '/usr/lib/firefox' 2>/dev/null || true
  sleep 0.4
fi
# Xvfb inside PRoot has no GPU: the Android GPU driver is not reachable from
# the guest. Forcing "GPU" rendering there (--ignore-gpu-blocklist,
# OOP canvas rasterization) only routes every frame through a software GL
# emulation, which was slower than Chromium's own software compositor and a
# source of black/blank tiles. Software compositing is the default; GPU paths
# remain available as an explicit experiment (Settings -> Browser).
# Chromium honours only the last --enable-features switch, so features are
# collected first and passed once.
CHROMIUM_FEATURES=ParallelDownloading
CHROMIUM_EXTRA_ARGS=()
if [ "${MICROOS_ENABLE_GPU:-0}" = "1" ] && [ "${MICROOS_DISABLE_GPU:-0}" != "1" ]; then
  CHROMIUM_FEATURES="$CHROMIUM_FEATURES,CanvasOopRasterization"
  CHROMIUM_EXTRA_ARGS+=(
    --ignore-gpu-blocklist
    --canvas-oop-rasterization
  )
else
  # Software compositing. This does not disable the software rasterizer.
  CHROMIUM_EXTRA_ARGS+=(--disable-gpu --disable-gpu-compositing)
fi
# Misty's GitHub extension (toolbar button: search, notifications, pull
# requests, and a clone command for the repository in the current tab).
MICROOS_GITHUB_EXTENSION=/usr/local/share/microos/extensions/github
if [ -f "$MICROOS_GITHUB_EXTENSION/manifest.json" ]; then
  CHROMIUM_EXTRA_ARGS+=(--load-extension="$MICROOS_GITHUB_EXTENSION")
fi
if [ "${MICROOS_HARDWARE_GPU_ONLY:-0}" = "1" ]; then
  # Opt-in only: disabling SwiftShader/software fallback can blank rendering on
  # devices where PRoot cannot expose a usable host GPU. Enable after device test.
  CHROMIUM_EXTRA_ARGS+=(--disable-software-rasterizer)
fi
CHROMIUM_EXTRA_ARGS+=(--enable-features="$CHROMIUM_FEATURES")
CHROMIUM_OFF=Translate,OptimizationHints,MediaRouter,CalculateNativeWinOcclusion
# Phones with 4 GB of RAM or less (Android itself keeps about half): two
# renderer processes instead of three. Tabs then share a renderer sooner,
# which saves a few hundred MB without changing how pages look.
CHROMIUM_RENDERERS=3
CHROMIUM_HEAP=512
MEM_KB="${MICROOS_MEM_KB:-$(awk '/^MemTotal:/ {print $2}' /proc/meminfo 2>/dev/null || echo 0)}"
if [ "${MEM_KB:-0}" -gt 0 ] && [ "$MEM_KB" -le 4400000 ]; then
  CHROMIUM_RENDERERS=2
fi
# With 3 GB or less Android starts closing apps while Chrome is opening. Use
# what Chrome for Android uses on such phones: its low-end mode (smaller image
# and tile caches), and no spare process waiting for the next tab. (Site
# isolation stays on: it protects logins, and turning it off saved little.)
if [ "${MEM_KB:-0}" -gt 0 ] && [ "$MEM_KB" -le 3200000 ]; then
  CHROMIUM_RENDERERS=1
  CHROMIUM_HEAP=384
  CHROMIUM_OFF="$CHROMIUM_OFF,SpareRendererForSitePerProcess"
  CHROMIUM_EXTRA_ARGS+=(--enable-low-end-device-mode)
fi
# Chromium's own single-instance handshake is unreliable here: its
# SingletonSocket lived under Android's cache directory, which the system may
# trim, and when the socket is unreachable the next process takes over the
# profile and starts a second full browser. Tapping Chrome then waited for that
# duplicate instead of reusing the open window. Reuse the running browser,
# focus it, and stay alive for as long as it runs so the caller's session has
# the same lifetime as a normal launch.
EXISTING_BROWSER=""
if [ "$OWNER_ALIVE" = 1 ]; then
  EXISTING_BROWSER="$OWNER"
  # Still starting? Wait for its window instead of racing it.
  for _ in $(seq 1 480); do
    case "$(cat "$STATE_FILE" 2>/dev/null)" in window|ready|exit*) break ;; esac
    [ -z "$(xdotool search --onlyvisible --class chromium 2>/dev/null)" ] || break
    kill -0 "$OWNER" 2>/dev/null || break
    sleep 0.25
  done
else
  for pid in $(pgrep -f 'user-data-dir=/home/microos-browser/.config/chromium' 2>/dev/null); do
    if is_browser_process "$pid"; then EXISTING_BROWSER="$pid"; break; fi
  done
fi
if [ -n "$EXISTING_BROWSER" ]; then
  echo "[microos] Chromium is already running (pid $EXISTING_BROWSER); focusing it"
  TARGET_URL=""
  for arg in "$@"; do
    case "$arg" in
      http://*|https://*|file://*|chrome://*) TARGET_URL="$arg"; break ;;
    esac
  done
  FOCUS_WINDOW=""
  if command -v xdotool >/dev/null 2>&1; then
    # The browser owns a 10x10 helper window as well as the real one. Focus the
    # largest visible window so the tap always raises the page, not an icon.
    FOCUS_AREA=0
    for wid in $(timeout 3 env DISPLAY="$DISPLAY" xdotool search --onlyvisible --class chromium 2>/dev/null); do
      geometry="$(timeout 3 env DISPLAY="$DISPLAY" xdotool getwindowgeometry --shell "$wid" 2>/dev/null || true)"
      width="$(printf '%s\n' "$geometry" | awk -F= '$1=="WIDTH"{print $2}')"
      height="$(printf '%s\n' "$geometry" | awk -F= '$1=="HEIGHT"{print $2}')"
      case "$width:$height" in ''|*[!0-9:]*) continue ;; esac
      area=$((width * height))
      if [ "$area" -gt "$FOCUS_AREA" ]; then
        FOCUS_AREA="$area"
        FOCUS_WINDOW="$wid"
      fi
    done
    if [ -n "$FOCUS_WINDOW" ]; then
      timeout 3 env DISPLAY="$DISPLAY" xdotool windowactivate --sync "$FOCUS_WINDOW" >/dev/null 2>&1 || true
      timeout 3 env DISPLAY="$DISPLAY" xdotool windowraise "$FOCUS_WINDOW" >/dev/null 2>&1 || true
      if [ -n "$TARGET_URL" ]; then
        sleep 0.3
        timeout 3 env DISPLAY="$DISPLAY" xdotool key --clearmodifiers ctrl+l >/dev/null 2>&1 || true
        timeout 3 env DISPLAY="$DISPLAY" xdotool type --clearmodifiers --delay 15 -- "$TARGET_URL" >/dev/null 2>&1 || true
        timeout 3 env DISPLAY="$DISPLAY" xdotool key --clearmodifiers Return >/dev/null 2>&1 || true
      fi
    fi
  fi
  report ready
  # The owner writes the final state itself.
  while kill -0 "$EXISTING_BROWSER" 2>/dev/null; do sleep 2; done
  [ "$OWNER_ALIVE" = 1 ] || report "exit 0"
  exit 0
fi

# Follows the new browser until its page is on screen (see STATE_FILE).
watch_browser_window() {
  local window="" wid width title mapped=0
  for _ in $(seq 1 1000); do
    if [ -z "$window" ]; then
      for wid in $(xdotool search --onlyvisible --class chromium 2>/dev/null); do
        width="$(xdotool getwindowgeometry --shell "$wid" 2>/dev/null | awk -F= '$1=="WIDTH"{print $2}' || true)"
        if [ "${width:-0}" -ge 300 ]; then window="$wid"; report window; break; fi
      done
    else
      mapped=$((mapped + 1))
      title="$(xdotool getwindowname "$window" 2>/dev/null || true)"
      case "$title" in
        ''|Chromium|Untitled*) [ "$mapped" -lt 40 ] || { report ready; return; } ;;
        *) report ready; return ;;
      esac
    fi
    sleep 0.25
  done
}

# TMPDIR moves the singleton socket out of Android's cache directory (which
# the system is free to trim at any time) and into the guest's /tmp.
# Chromium refuses to make its window narrower than 500 DIP. On the 480 px
# phone screen that clipped the close button and 20 px of every page, so scale
# the UI by the small factor needed to fit the actual display.
SCREEN_WIDTH="$(xdpyinfo -display "$DISPLAY" 2>/dev/null | awk '/dimensions:/ {split($2, size, "x"); print size[1]; exit}')"
if [ -n "${SCREEN_WIDTH:-}" ] && [ "$SCREEN_WIDTH" -ge 320 ] && [ "$SCREEN_WIDTH" -lt 500 ]; then
  CHROMIUM_EXTRA_ARGS+=(--force-device-scale-factor="$(awk -v width="$SCREEN_WIDTH" 'BEGIN {printf "%.3f", width / 500}')")
else
  CHROMIUM_EXTRA_ARGS+=(--force-device-scale-factor=1)
fi
watch_browser_window &
WATCHER=$!
CODE=0
runuser -u microos-browser -- env DISPLAY="$DISPLAY" PULSE_SERVER="$PULSE_SERVER" DBUS_SESSION_BUS_ADDRESS="$DBUS_SESSION_BUS_ADDRESS" HOME="$BROWSER_HOME" TMPDIR=/tmp XDG_CONFIG_HOME="$BROWSER_HOME/.config" XDG_CACHE_HOME="$BROWSER_HOME/.cache" "$CHROMIUM_BIN" \
  "${CHROMIUM_EXTRA_ARGS[@]}" \
  --no-sandbox \
  --disable-gpu-sandbox \
  --process-per-site \
  --disable-background-networking \
  --disable-features="$CHROMIUM_OFF" \
  --disable-background-timer-throttling \
  --disable-renderer-backgrounding \
  --disable-backgrounding-occluded-windows \
  --autoplay-policy=no-user-gesture-required \
  --enable-quic \
  --renderer-process-limit="$CHROMIUM_RENDERERS" \
  --js-flags="--max-old-space-size=$CHROMIUM_HEAP" \
  --disable-dev-shm-usage --no-first-run \
  --disable-crash-reporter \
  --disable-session-crashed-bubble --hide-crash-restore-bubble \
  --password-store=basic \
  --disable-low-res-tiling \
  --disk-cache-size=67108864 --media-cache-size=16777216 \
  --start-maximized \
  --user-data-dir="$BROWSER_HOME/.config/chromium" "$@" || CODE=$?
kill "$WATCHER" 2>/dev/null || true
report "exit $CODE"
echo "[microos] Chromium ended with code $CODE"
exit "$CODE"
BROWSER
chmod 755 /usr/local/bin/start-browser.sh

cat > /usr/local/bin/start-firefox.sh <<'BROWSER'
#!/usr/bin/env bash
set -euo pipefail
export DISPLAY="${DISPLAY:-:0}"
export PULSE_SERVER="${PULSE_SERVER:-unix:/tmp/microos-pulse.sock}"
BROWSER_HOME=/home/microos-browser
FIREFOX_BIN="$(command -v firefox || true)"
if [ -z "$FIREFOX_BIN" ]; then
  echo "[microos] Firefox is not installed in this rootfs image" >&2
  exit 127
fi
FIREFOX_PROFILE="$BROWSER_HOME/.mozilla/microos"
install -d -o microos-browser -g microos-browser -m 700 "$BROWSER_HOME" "$BROWSER_HOME/.mozilla" "$FIREFOX_PROFILE"
FIREFOX_PREFS="$FIREFOX_PROFILE/prefs.js"
if ! grep -q 'browser.toolbars.bookmarks.visibility' "$FIREFOX_PREFS" 2>/dev/null; then
  printf '%s\n' 'user_pref("browser.toolbars.bookmarks.visibility", "always");' >> "$FIREFOX_PREFS"
fi
if ! grep -q 'browser.startup.homepage' "$FIREFOX_PREFS" 2>/dev/null; then
  printf '%s\n' 'user_pref("browser.startup.homepage", "about:home");' >> "$FIREFOX_PREFS"
  printf '%s\n' 'user_pref("browser.startup.page", 1);' >> "$FIREFOX_PREFS"
fi
if ! grep -q 'browser.shell.checkDefaultBrowser' "$FIREFOX_PREFS" 2>/dev/null; then
  printf '%s\n' 'user_pref("browser.shell.checkDefaultBrowser", false);' >> "$FIREFOX_PREFS"
fi
if ! grep -q 'browser.download.dir' "$FIREFOX_PREFS" 2>/dev/null; then
  printf '%s\n' 'user_pref("browser.download.dir", "/mnt/android/Download");' \
    'user_pref("browser.download.folderList", 2);' \
    'user_pref("browser.download.useDownloadDir", true);' \
    'user_pref("browser.download.manager.showWhenStarting", false);' >> "$FIREFOX_PREFS"
fi
chown microos-browser:microos-browser "$FIREFOX_PREFS"
# Only one engine should own the remote desktop at a time.
pkill -u microos-browser -f '[c]hromium|[c]hrome' 2>/dev/null || true
sleep 0.4
# Run a regular Firefox window (not kiosk/app mode), then maximize it through
# Openbox once its real X11 window is available.
runuser -u microos-browser -- env DISPLAY="$DISPLAY" PULSE_SERVER="$PULSE_SERVER" HOME="$BROWSER_HOME" \
  MOZ_ENABLE_WAYLAND=0 MOZ_DISABLE_CONTENT_SANDBOX=1 MOZ_DISABLE_GMP_SANDBOX=1 \
  "$FIREFOX_BIN" --profile "$FIREFOX_PROFILE" --new-window "$@" &
FIREFOX_PID=$!
for attempt in $(seq 1 40); do
  WINDOW_ID="$(xdotool search --onlyvisible --class firefox 2>/dev/null | head -n 1 || true)"
  if [ -n "$WINDOW_ID" ]; then
    xdotool windowactivate --sync "$WINDOW_ID" 2>/dev/null || true
    xdotool key --clearmodifiers alt+F10 2>/dev/null || true
    break
  fi
  kill -0 "$FIREFOX_PID" 2>/dev/null || break
  sleep 0.2
done
wait "$FIREFOX_PID"
BROWSER
chmod 755 /usr/local/bin/start-firefox.sh

# Compatibility alias for older launchers; the canonical script switches engines.
cat > /usr/local/bin/microos-browse <<'BROWSER'
#!/usr/bin/env bash
exec /usr/local/bin/start-browser.sh "$@"
BROWSER
chmod 755 /usr/local/bin/microos-browse

# Starts a Linux program and tells the app when its window is really there,
# with the same states as the browser (see start-browser.sh).
cat > /usr/local/bin/microos-app <<'RUN'
#!/usr/bin/env bash
set -u
export DISPLAY="${DISPLAY:-:0}"
export DBUS_SESSION_BUS_ADDRESS="${DBUS_SESSION_BUS_ADDRESS:-unix:path=/nonexistent}"
STATE_FILE=/tmp/.microos/app.state
mkdir -p /tmp/.microos
report() { printf '%s\n' "$*" >"$STATE_FILE.new" 2>/dev/null && mv -f "$STATE_FILE.new" "$STATE_FILE" 2>/dev/null || true; }
visible() { xdotool search --onlyvisible --name '.' 2>/dev/null | sort; }
report starting
BEFORE="$(visible)"
(
  for _ in $(seq 1 1000); do
    for wid in $(comm -13 <(printf '%s\n' "$BEFORE") <(visible)); do
      width="$(xdotool getwindowgeometry --shell "$wid" 2>/dev/null | awk -F= '$1=="WIDTH"{print $2}' || true)"
      if [ "${width:-0}" -ge 150 ]; then sleep 0.6; report ready; exit 0; fi
    done
    sleep 0.3
  done
) &
WATCHER=$!
"$@"
CODE=$?
kill "$WATCHER" 2>/dev/null
report "exit $CODE"
exit "$CODE"
RUN
chmod 755 /usr/local/bin/microos-app

cat > /usr/local/bin/microos-browser-control <<'BROWSER'
#!/usr/bin/env bash
set -euo pipefail
export DISPLAY="${DISPLAY:-:0}"
ACTION="${1:-}"
case "$ACTION" in
  back)          KEY='alt+Left' ;;
  forward)       KEY='alt+Right' ;;
  reload)        KEY='ctrl+r' ;;
  new-tab)       KEY='ctrl+t' ;;
  close-tab)     KEY='ctrl+w' ;;
  new-window)    KEY='ctrl+n' ;;
  focus-address) KEY='ctrl+l' ;;
  home)          KEY='alt+Home' ;;
  bookmarks)     KEY='ctrl+shift+b' ;;
  fullscreen)    KEY='F11' ;;
  zoom-in)       KEY='ctrl+plus' ;;
  zoom-out)      KEY='ctrl+minus' ;;
  zoom-reset)    KEY='ctrl+0' ;;
  window-minimize|window-maximize|window-restore|window-close) KEY='' ;;
  *) echo "Unsupported browser action: $ACTION" >&2; exit 2 ;;
esac

# Select the real Linux browser window. Do not depend on EWMH
# _NET_ACTIVE_WINDOW: some Xvfb/proot window-manager configurations omit it.
WINDOW_ID="$(xdotool search --class 'chromium|Chromium|chrome|Chrome|firefox|Firefox|Navigator' 2>/dev/null | tail -n 1 || true)"
if [ -z "$WINDOW_ID" ]; then
  echo "[microos] no Chromium/Firefox window is available" >&2
  exit 1
fi

case "$ACTION" in
  window-minimize)
    exec xdotool windowminimize "$WINDOW_ID"
    ;;
  window-maximize)
    xdotool windowstate --add MAXIMIZED_VERT "$WINDOW_ID"
    exec xdotool windowstate --add MAXIMIZED_HORZ "$WINDOW_ID"
    ;;
  window-restore)
    xdotool windowmap "$WINDOW_ID" 2>/dev/null || true
    xdotool windowstate --remove MAXIMIZED_VERT "$WINDOW_ID" 2>/dev/null || true
    xdotool windowstate --remove MAXIMIZED_HORZ "$WINDOW_ID" 2>/dev/null || true
    exec xdotool windowfocus --sync "$WINDOW_ID"
    ;;
  window-close)
    exec xdotool windowclose "$WINDOW_ID"
    ;;
  *)
    xdotool windowraise "$WINDOW_ID" 2>/dev/null || true
    xdotool windowfocus --sync "$WINDOW_ID"
    exec xdotool key --clearmodifiers "$KEY"
    ;;
esac
BROWSER
chmod 755 /usr/local/bin/microos-browser-control

# -----------------------------------------------------------------------------
# 6. Desktop applications
#    Preinstall the everyday Linux software set so the desktop is useful on the
#    first launch, not an empty shell. Blender, the creative suite and the Git
#    GUIs are installed explicitly. --no-install-recommends keeps the image
#    small enough for a phone while still installing every required runtime.
# -----------------------------------------------------------------------------
stage 86 "Installing desktop applications"
# Install in small groups so one unavailable package cannot block Blender or
# the rest of the desktop suite.
for group in \
  "blender" \
  "gimp inkscape" \
  "vlc mpv ffmpeg" \
  "pcmanfm mousepad galculator file-roller ristretto evince" \
  "git-cola gitg geany sqlitebrowser" \
  "libreoffice-writer libreoffice-calc" \
  "fonts-noto-core fonts-noto-color-emoji"; do
  # shellcheck disable=SC2086
  apt-get install "${APT_OPTS[@]}" $group \
    || warn "desktop application group failed: $group"
done

# The same artwork used by Launchpad is copied into the guest by the app (or
# mounted by prebake_rootfs.sh). Installing it into hicolor guarantees that
# pcmanfm and Openbox show Blender, Chrome, GIMP, ... with their real icons
# instead of generic application glyphs.
stage 87 "Installing desktop shortcuts and icons"
ICON_DIR=/usr/share/icons/hicolor/256x256/apps
DESKTOP_DIR=/root/Desktop
install -d "$ICON_DIR" "$DESKTOP_DIR"
for icon in blender calc chrome files geany gimp gitcola inkscape texteditor vlc writer; do
  if [ -f "/root/.microos/icons/$icon.png" ]; then
    install -m 644 "/root/.microos/icons/$icon.png" "$ICON_DIR/microos-$icon.png"
  fi
done
icon_for() {
  if [ -f "$ICON_DIR/microos-$1.png" ]; then
    printf 'microos-%s' "$1"
  else
    printf '%s' "$2"
  fi
}
write_shortcut() {
  local file="$1"
  local label="$2"
  local exec_line="$3"
  local icon="$4"
  cat > "$DESKTOP_DIR/$file.desktop" <<DESKTOP
[Desktop Entry]
Type=Application
Version=1.0
Name=$label
Exec=$exec_line
Icon=$icon
Terminal=false
StartupNotify=true
DESKTOP
  chmod 755 "$DESKTOP_DIR/$file.desktop"
  if command -v gio >/dev/null 2>&1; then
    gio set "$DESKTOP_DIR/$file.desktop" metadata::trusted true 2>/dev/null || true
  fi
}
write_shortcut chrome 'Chrome' '/usr/local/bin/start-browser.sh' "$(icon_for chrome chromium-browser)"
write_shortcut blender 'Blender' 'blender' "$(icon_for blender blender)"
write_shortcut files 'Files' 'pcmanfm' "$(icon_for files system-file-manager)"
write_shortcut texteditor 'Text Editor' 'mousepad' "$(icon_for texteditor accessories-text-editor)"
write_shortcut gimp 'GIMP' 'gimp' "$(icon_for gimp gimp)"
write_shortcut inkscape 'Inkscape' 'inkscape' "$(icon_for inkscape inkscape)"
write_shortcut vlc 'VLC' 'vlc' "$(icon_for vlc vlc)"
write_shortcut writer 'LibreOffice Writer' 'libreoffice --writer' "$(icon_for writer libreoffice-writer)"
write_shortcut calc 'LibreOffice Calc' 'libreoffice --calc' "$(icon_for calc libreoffice-calc)"
write_shortcut geany 'Geany' 'geany' "$(icon_for geany geany)"
write_shortcut gitcola 'Git Cola' 'git-cola' "$(icon_for gitcola git-cola)"
# The runtime can re-supply the PNGs on the next setup run.
rm -rf /root/.microos/icons

# Browser extensions staged by the image build (tool/browser-extensions).
if [ -d /root/.microos/extensions/github ]; then
  rm -rf /usr/local/share/microos/extensions/github
  install -d -m 755 /usr/local/share/microos/extensions
  cp -r /root/.microos/extensions/github /usr/local/share/microos/extensions/github
  chmod -R a+rX /usr/local/share/microos/extensions
  rm -rf /root/.microos/extensions
fi

# Small automation-friendly Chromium launcher shared by OpenCode, Playwright
# and Puppeteer. It always runs headless-safe flags; callers may add their own
# --headless flag. The desktop still uses start-browser.sh directly.
cat > /usr/local/bin/chrome <<'CHROME'
#!/usr/bin/env bash
set -euo pipefail
BIN="$(command -v chromium || command -v chromium-browser || true)"
if [ -z "$BIN" ]; then
  echo "[microos] Chromium is not installed" >&2
  exit 127
fi
exec "$BIN" \
  --no-sandbox \
  --disable-gpu-sandbox \
  --disable-dev-shm-usage \
  --disable-crash-reporter \
  --no-first-run \
  --no-default-browser-check \
  "$@"
CHROME
chmod 755 /usr/local/bin/chrome
ln -sfn /usr/local/bin/chrome /usr/local/bin/google-chrome
ln -sfn /usr/local/bin/chrome /usr/local/bin/google-chrome-stable
ln -sfn /usr/local/bin/chrome /usr/local/bin/chromium-browser
ln -sfn /usr/local/bin/chrome /usr/local/bin/chromium-headless

cat > /usr/local/bin/microos-chrome-headless <<'CHROME_HEADLESS'
#!/usr/bin/env bash
exec /usr/local/bin/chrome --headless=new --disable-gpu "$@"
CHROME_HEADLESS
chmod 755 /usr/local/bin/microos-chrome-headless

cat > /usr/local/bin/microos-youtube <<'YOUTUBE'
#!/usr/bin/env bash
exec /usr/local/bin/start-browser.sh --new-window https://www.youtube.com/
YOUTUBE
chmod 755 /usr/local/bin/microos-youtube

# -----------------------------------------------------------------------------
# 7. ZRAM
#    ZRAM is a kernel feature owned by Android. A proot guest shares the host
#    kernel and cannot create or re-configure swap devices (swapon returns
#    EPERM). We install the tools and report the real numbers rather than
#    pretending we can enable it from inside the container.
# -----------------------------------------------------------------------------
stage 88 "Configuring memory"
apt-get install "${APT_OPTS[@]}" zram-tools 2>/dev/null || warn "zram-tools not installed"

if [ -e /sys/block/zram0 ]; then
  log "zram0 is present and managed by the Android kernel"
  if swapon --show 2>/dev/null | grep -q zram; then
    log "Android ZRAM swap is active; the guest shares it"
  else
    log "ZRAM device exists but no swap is active on it"
  fi
else
  log "no zram device exposed on this device"
fi

cat > /usr/local/bin/microos-mem <<'EOF'
#!/bin/sh
echo "Memory (host kernel, shared by the guest):"
awk '/MemTotal|MemAvailable|SwapTotal|SwapFree/ {printf "  %-14s %8.1f MB\n", $1, $2/1024}' /proc/meminfo
echo
echo "ZRAM:"
if [ -e /sys/block/zram0/mm_stat ]; then
  awk '{printf "  original %6.1f MB -> compressed %6.1f MB\n", $1/1048576, $2/1048576}' /sys/block/zram0/mm_stat
else
  echo "  not exposed by this kernel"
fi
EOF
chmod 755 /usr/local/bin/microos-mem

# -----------------------------------------------------------------------------
# 8. TLS certificates + OpenCode agent
# -----------------------------------------------------------------------------
stage 90 "Refreshing TLS certificates"
apt-get install "${APT_OPTS[@]}" ca-certificates || warn "ca-certificates package failed"
update-ca-certificates --fresh || warn "certificate refresh failed; retrying once"
update-ca-certificates || true

stage 91 "Installing OpenCode"
# Keep npm's V8 heap bounded for low-memory Android devices running proot.
# The official installer is preferred; npm is a bounded fallback, not a
# prerequisite for the rest of the Linux environment.
export NODE_OPTIONS="--max-old-space-size=384"
apt-get install "${APT_OPTS[@]}" curl wget unzip tar ca-certificates || warn "OpenCode prerequisites could not all be installed"
mkdir -p "$TMPDIR"
chmod 1777 "$TMPDIR"
update-ca-certificates || true

if ! command -v opencode >/dev/null 2>&1 && [ ! -x /root/.opencode/bin/opencode ]; then
  installed=0
  for attempt in 1 2 3; do
    log "OpenCode installer download attempt $attempt/3"
    rm -f /tmp/opencode-install.sh
    if curl --silent --show-error --fail --location \
        --connect-timeout 15 --max-time 90 --retry 2 --retry-delay 3 \
        --retry-all-errors \
        https://opencode.ai/install --output /tmp/opencode-install.sh \
        && [ -s /tmp/opencode-install.sh ]; then
      log "OpenCode installer downloaded ($(wc -c < /tmp/opencode-install.sh) bytes)"
      if timeout 240 bash /tmp/opencode-install.sh; then
        if command -v opencode >/dev/null 2>&1 || [ -x /root/.opencode/bin/opencode ]; then
          installed=1
          break
        fi
        warn "installer exited successfully but no OpenCode executable was found"
      else
        warn "OpenCode installer failed or timed out on attempt $attempt"
      fi
    else
      warn "OpenCode installer download failed or timed out on attempt $attempt"
    fi
    sleep $((attempt * 5))
  done
  if [ "$installed" -ne 1 ]; then
    warn "OpenCode not installed. Skipping npm fallback to avoid exhausting phone RAM; Linux remains usable."
  fi
fi

# Verify the binary exists; a successful download attempt alone is not proof.
if command -v opencode >/dev/null 2>&1; then
  log "OpenCode verified: $(command -v opencode)"
  opencode --version 2>&1 | head -n 1 || true
elif [ -x /root/.opencode/bin/opencode ]; then
  log "OpenCode verified: /root/.opencode/bin/opencode"
  /root/.opencode/bin/opencode --version 2>&1 | head -n 1 || true
else
  warn "OpenCode verification failed: executable not found; Linux setup will continue without it"
fi

# Claude Code, pre-installed next to OpenCode. Anthropic's native installer
# puts the binary in /root/.local/bin/claude (already on PATH).
if ! command -v claude >/dev/null 2>&1 && [ ! -x /root/.local/bin/claude ]; then
  for attempt in 1 2 3; do
    log "Claude Code installer download attempt $attempt/3"
    rm -f /tmp/claude-install.sh
    if curl --silent --show-error --fail --location \
        --connect-timeout 15 --max-time 90 --retry 2 --retry-delay 3 \
        --retry-all-errors \
        https://claude.ai/install.sh --output /tmp/claude-install.sh \
        && [ -s /tmp/claude-install.sh ]; then
      if timeout 300 bash /tmp/claude-install.sh; then
        if command -v claude >/dev/null 2>&1 || [ -x /root/.local/bin/claude ]; then
          break
        fi
        warn "Claude Code installer finished but no claude executable was found"
      else
        warn "Claude Code installer failed or timed out on attempt $attempt"
      fi
    else
      warn "Claude Code installer download failed or timed out on attempt $attempt"
    fi
    sleep $((attempt * 5))
  done
fi
rm -f /tmp/claude-install.sh
if command -v claude >/dev/null 2>&1 || [ -x /root/.local/bin/claude ]; then
  log "Claude Code verified: $(command -v claude || echo /root/.local/bin/claude)"
else
  warn "Claude Code not installed; opening it from Launchpad installs it later"
fi

# Give OpenCode a ready-to-use headless browser. The Playwright MCP server is
# installed into the pre-baked image by prebake_rootfs.sh; this configuration
# points it at the native Chromium wrapper and never needs a desktop window.
# Chromium runs with --no-sandbox because Android PRoot has no user namespaces.
mkdir -p /root/.config/opencode
cat > /root/.config/opencode/opencode.json <<'OPENCODE'
{
  "$schema": "https://opencode.ai/config.json",
  "mcp": {
    "servers": {
      "playwright": {
        "type": "local",
        "command": [
          "/usr/local/bin/playwright-mcp",
          "--headless",
          "--browser",
          "chromium",
          "--executable-path",
          "/usr/local/bin/chrome",
          "--no-sandbox",
          "--viewport-size",
          "1280x720"
        ],
        "timeout": {
          "startup": 60000,
          "catalog": 60000
        }
      }
    }
  }
}
OPENCODE
chmod 644 /root/.config/opencode/opencode.json

# The TUI uses the same macOS Terminal profile as the shell that launched it.
# The terminal app supplies OPENCODE_CLI_CONFIG_CONTENT per tab; this file is
# the safe default for X11 terminals and for a first `opencode` run.
cat > /root/.config/opencode/cli.json <<'OPENCODE_CLI'
{
  "$schema": "https://opencode.ai/v2/cli.json",
  "theme": {
    "name": "github",
    "mode": "light"
  },
  "highlights": false
}
OPENCODE_CLI
chmod 644 /root/.config/opencode/cli.json

# Smart Mode ships an OpenCode plugin. The first time OpenCode sees a plugin it
# installs @opencode-ai/plugin (about 60 MB of npm packages) into its config
# folder and waits for it before starting: on a phone that is a long blank
# screen on the first launch, and a failure when offline. Install it here, at
# the bundled OpenCode's version, so the first start is instant and offline.
oc_bin="$(command -v opencode 2>/dev/null || echo /root/.opencode/bin/opencode)"
# 1.x prints "1.19.6", 2.x prints "opencode v2.6.7".
oc_version="$("$oc_bin" --version 2>/dev/null | head -n 1 | grep -oE '[0-9]+\.[0-9]+\.[0-9]+' | head -n 1)"
# The SDK moved to a new npm name with 2.x.
case "$oc_version" in 1.*) oc_sdk=@opencode-ai/plugin ;; *) oc_sdk=@opencode/plugin ;; esac
if [ -n "$oc_version" ] && command -v npm >/dev/null 2>&1; then
  if ( cd /root/.config/opencode \
      && printf '{\n  "dependencies": {\n    "%s": "%s"\n  }\n}\n' "$oc_sdk" "$oc_version" > package.json \
      && timeout 300 npm install --no-audit --no-fund --loglevel=error ); then
    log "OpenCode plugin SDK $oc_version preinstalled"
  else
    log "warning: could not preinstall the OpenCode plugin SDK; OpenCode fetches it on first start"
  fi
fi

# -----------------------------------------------------------------------------
# 9. Local JAR / Minecraft inspection helper
#    Works on files the user has downloaded to Android shared storage. It does
#    not download, bundle, or redistribute Minecraft game assets.
# -----------------------------------------------------------------------------
stage 93 "Preparing local JAR inspection tools"
cat > /usr/local/bin/microos-jar <<'JAR'
#!/usr/bin/env python3
import pathlib
import stat
import sys
import zipfile

def usage():
    print("Usage:")
    print("  microos-jar inspect <file.jar>")
    print("  microos-jar extract <file.jar> [destination]")
    raise SystemExit(2)

if len(sys.argv) < 3 or sys.argv[1] not in {"inspect", "extract"}:
    usage()

action = sys.argv[1]
source = pathlib.Path(sys.argv[2]).expanduser()
if not source.is_file():
    raise SystemExit(f"File not found: {source}")

try:
    archive = zipfile.ZipFile(source)
except (OSError, zipfile.BadZipFile) as error:
    raise SystemExit(f"Not a readable ZIP/JAR archive: {error}")

with archive:
    entries = archive.infolist()
    assets = [entry for entry in entries if entry.filename.startswith("assets/")]
    total = sum(entry.file_size for entry in entries)
    print(f"Archive: {source}")
    print(f"Entries: {len(entries)}")
    print(f"Uncompressed size: {total:,} bytes")
    print(f"assets/ entries: {len(assets)}")
    if action == "inspect":
        for entry in entries[:80]:
            print(f"{entry.file_size:>12,}  {entry.filename}")
        if len(entries) > 80:
            print(f"... {len(entries) - 80} more entries")
        raise SystemExit(0)

    destination = pathlib.Path(sys.argv[3]).expanduser() if len(sys.argv) > 3 else source.with_name(source.name + ".extracted")
    destination.mkdir(parents=True, exist_ok=True)
    root = destination.resolve()
    written = 0
    for entry in entries:
        name = pathlib.PurePosixPath(entry.filename)
        if name.is_absolute() or ".." in name.parts:
            print(f"Skipping unsafe path: {entry.filename}", file=sys.stderr)
            continue
        mode = entry.external_attr >> 16
        if stat.S_ISLNK(mode):
            print(f"Skipping symlink entry: {entry.filename}", file=sys.stderr)
            continue
        target = (root / pathlib.Path(*name.parts)).resolve()
        if target != root and root not in target.parents:
            print(f"Skipping unsafe path: {entry.filename}", file=sys.stderr)
            continue
        if entry.is_dir():
            target.mkdir(parents=True, exist_ok=True)
            continue
        target.parent.mkdir(parents=True, exist_ok=True)
        with archive.open(entry) as incoming, target.open("wb") as outgoing:
            while True:
                chunk = incoming.read(1024 * 1024)
                if not chunk:
                    break
                outgoing.write(chunk)
        written += 1
    print(f"Extracted {written} files to: {root}")
JAR
chmod 755 /usr/local/bin/microos-jar

# -----------------------------------------------------------------------------
# 10. Shell defaults, git, projects
# -----------------------------------------------------------------------------
stage 94 "Finalising shell"
cat > /etc/profile.d/microos.sh <<'EOF'
export PATH="/root/.opencode/bin:/root/.local/bin:$PATH"
export LANG=en_US.UTF-8
export LC_ALL=en_US.UTF-8
export TERM=xterm-256color
export DISPLAY=:0
export PULSE_SERVER=unix:/tmp/microos-pulse.sock
export CHROME_BIN=/usr/local/bin/chrome
export CHROME_PATH=/usr/local/bin/chrome
export CHROMIUM_BIN=/usr/local/bin/chrome
export PUPPETEER_EXECUTABLE_PATH=/usr/local/bin/chrome
export PLAYWRIGHT_BROWSERS_PATH=/opt/ms-playwright
export NODE_PATH=/opt/node-global
[ -d /mnt/android ] && export MICROOS_STORAGE=/mnt/android
EOF
chmod 644 /etc/profile.d/microos.sh

git config --global --add safe.directory '*'
git config --global init.defaultBranch main
git config --global credential.helper store
git config --global user.name "MicroOS User" 2>/dev/null
git config --global user.email "microos@localhost" 2>/dev/null

# The prompt and greeting of a Mac's Terminal.
mkdir -p /usr/local/share/misty
cat > /usr/local/share/misty/prompt.sh <<'PROMPT'
# Written by Misty OS and updated with the app. To change the prompt, set PS1
# in ~/.bashrc after the line that reads this file.
PS1='\u@misty \W % '
case $- in
  *i*)
    if [ -z "$MISTY_GREETED" ] && [ -t 1 ]; then
      export MISTY_GREETED=1
      mkdir -p ~/.cache
      [ -s ~/.cache/misty-last-login ] && printf 'Last login: %s on %s\n' "$(cat ~/.cache/misty-last-login)" "$(basename "$(tty)")"
      date '+%a %b %e %H:%M:%S' > ~/.cache/misty-last-login
    fi
    ;;
esac
PROMPT
chmod 644 /usr/local/share/misty/prompt.sh

cat >> /root/.bashrc <<'EOF'

# --- MicroOS ---------------------------------------------------------------
export PATH="/root/.opencode/bin:/root/.local/bin:$PATH"
export DISPLAY=:0
export PULSE_SERVER=unix:/tmp/microos-pulse.sock
export CHROME_BIN=/usr/local/bin/chrome
export CHROME_PATH=/usr/local/bin/chrome
export CHROMIUM_BIN=/usr/local/bin/chrome
export PUPPETEER_EXECUTABLE_PATH=/usr/local/bin/chrome
export XCURSOR_THEME=WhiteSur-cursors
export XCURSOR_SIZE=24
. /usr/local/share/misty/prompt.sh
command -v microos-mem >/dev/null && :
alias ll='ls -alF'
[ -d /mnt/android ] && alias phone='cd /mnt/android'
EOF

# -----------------------------------------------------------------------------
# 11. Display bridge + browser launcher
# -----------------------------------------------------------------------------
stage 96 "Writing display bridge"
# Resizes the shared Xvfb screen with RandR. The native X11 bridge runs this
# whenever the Android window changes shape (rotation, split screen, Desktop vs
# Mobile layout), so the Linux desktop always fills its window instead of a
# letterboxed 1280x720 strip with unreadably small text on phones.
cat > /usr/local/bin/microos-resize <<'RESIZE'
#!/usr/bin/env bash
set -u
WIDTH="${1:-}"
HEIGHT="${2:-}"
case "$WIDTH:$HEIGHT" in
  *[!0-9:]*|:*|*:) echo "usage: microos-resize WIDTH HEIGHT" >&2; exit 2 ;;
esac
export DISPLAY="${DISPLAY:-:0}"
MODE="${WIDTH}x${HEIGHT}"
CURRENT="$(xrandr --current 2>/dev/null)" || { echo "[microos] xrandr cannot reach $DISPLAY" >&2; exit 1; }
OUTPUT="$(printf '%s\n' "$CURRENT" | awk '$2 == "connected" {print $1; exit}')"
[ -n "$OUTPUT" ] || OUTPUT=screen
if ! printf '%s\n' "$CURRENT" | grep -Eq "^[[:space:]]+${MODE}[[:space:]]"; then
  xrandr --newmode "$MODE" 0 "$WIDTH" 0 0 0 "$HEIGHT" 0 0 0 2>/dev/null || true
  xrandr --addmode "$OUTPUT" "$MODE" 2>/dev/null || true
fi
exec xrandr --output "$OUTPUT" --mode "$MODE"
RESIZE
chmod 755 /usr/local/bin/microos-resize

cat > /root/.microos/start-gui.sh <<'EOF'
#!/usr/bin/env bash
set -Eeuo pipefail
export DISPLAY="${DISPLAY:-:0}"
export XCURSOR_THEME=WhiteSur-cursors
export XCURSOR_SIZE=24
export PULSE_SERVER=unix:/tmp/microos-pulse.sock
export XDG_RUNTIME_DIR=/tmp/microos-runtime
# The visible desktop size follows the Android window (see microos-resize).
# Xvfb allocates a square maximum once so either orientation fits without
# restarting the X server.
GEOMETRY="${MICROOS_DESKTOP_GEOMETRY:-1280x720}"
GEOMETRY="${GEOMETRY%x24}"
DESKTOP_WIDTH="${GEOMETRY%%x*}"
DESKTOP_HEIGHT="${GEOMETRY#*x}"
case "$DESKTOP_WIDTH:$DESKTOP_HEIGHT" in
  *[!0-9:]*|:*|*:) DESKTOP_WIDTH=1280; DESKTOP_HEIGHT=720 ;;
esac
MAX_GEOMETRY="${MICROOS_DESKTOP_MAX:-2560x2560}"
SOCKET=/tmp/microos-x11.sock
AUDIO_SOCKET=/tmp/microos-audio.sock
AUDIO_FIFO=/tmp/microos-audio.pcm
LOG=/tmp/.microos
mkdir -p "$LOG" "$XDG_RUNTIME_DIR"; chmod 700 "$XDG_RUNTIME_DIR"
STATE="$XDG_RUNTIME_DIR/desktop.state"

desktop_healthy() {
  # The supervisor records the three session PIDs it started. kill -0 is a
  # builtin, so the common "reuse the open desktop" path costs one xset call
  # instead of four pgrep scans (about 0.7 s on a phone).
  if [ -r "$STATE" ]; then
    # shellcheck disable=SC1090
    . "$STATE"
    [ -n "${STATE_XVFB:-}" ] && kill -0 "$STATE_XVFB" 2>/dev/null || return 1
    [ -n "${STATE_OPENBOX:-}" ] && kill -0 "$STATE_OPENBOX" 2>/dev/null || return 1
    [ -n "${STATE_BRIDGE:-}" ] && kill -0 "$STATE_BRIDGE" 2>/dev/null || return 1
  else
    pgrep -x Xvfb >/dev/null 2>&1 || return 1
    pgrep -x openbox >/dev/null 2>&1 || return 1
    pgrep -f '^microos-xbridge .*--socket /tmp/microos-x11\.sock' >/dev/null 2>&1 || return 1
  fi
  [ -S "$SOCKET" ] || return 1
  xset -display "$DISPLAY" q >/dev/null 2>&1 || return 1
}

write_state() {
  printf 'STATE_XVFB=%s\nSTATE_OPENBOX=%s\nSTATE_BRIDGE=%s\n' \
    "$XVFB_PID" "$OPENBOX_PID" "$BRIDGE_PID" >"$STATE" 2>/dev/null || true
}

announce_ready() {
  local size
  size="$(xdpyinfo -display "$DISPLAY" 2>/dev/null | awk '/dimensions:/ {print $2; exit}')"
  echo "[microos] native display $DISPLAY ready (${size:-${DESKTOP_WIDTH}x${DESKTOP_HEIGHT}} of $MAX_GEOMETRY, Openbox, socket $SOCKET, audio $AUDIO_SOCKET)"
}

# Launching a GUI app runs this script. A healthy desktop must be reused:
# tearing it down (the old behaviour) made every launch wait for a full X
# restart and left orphaned bridges holding the socket, so the app waited
# forever for a screen that would never arrive. Print the same ready line the
# app already watches for, then leave the existing session untouched.
if desktop_healthy; then
  announce_ready
  exit 0
fi

# Serialise the startup path only. The lock is released once the session is
# ready, so a crashed supervisor never blocks the next launch.
exec 9>"$LOG/desktop.lock"
if ! flock -w 60 9; then
  echo "[microos] ERROR: another desktop launch is still starting" >&2
  exit 1
fi
if desktop_healthy; then
  announce_ready
  exit 0
fi

# Only a broken session reaches this point. Remove every piece of it, including
# bridges orphaned by an earlier crash that would otherwise keep the socket.
rm -f "$STATE"
for process in microos-audio microos-xbridge pulseaudio openbox pcmanfm Xvfb; do
  pkill -9 -x "$process" 2>/dev/null || true
done
# Chromium/Firefox keep separate processes and a singleton profile lock. Kill
# them with the old X server so a restarted desktop always gets a fresh window.
pkill -9 -f 'user-data-dir=/home/microos-browser' 2>/dev/null || true
pkill -9 -x firefox 2>/dev/null || true
for _ in $(seq 1 20); do pgrep -x Xvfb >/dev/null 2>&1 || break; sleep 0.05; done
rm -f "$SOCKET" "$AUDIO_SOCKET" "$AUDIO_FIFO" /tmp/microos-pulse.sock
rm -f /tmp/.X0-lock /tmp/.X11-unix/X0
export DBUS_SESSION_BUS_ADDRESS=unix:path=/nonexistent DBUS_SYSTEM_BUS_ADDRESS=unix:path=/nonexistent

# The X server starts first and loads while audio comes up.
Xvfb "$DISPLAY" -screen 0 "${MAX_GEOMETRY}x24" -nolisten tcp -ac -noreset -dpi 96 >"$LOG/xvfb.log" 2>&1 &
XVFB_PID=$!

# Audio comes up first: the bridge creates the FIFO, then PulseAudio opens its
# pipe sink. This order prevents the sink from blocking on a missing reader.
if [ -x /usr/local/bin/microos-audio ]; then
  microos-audio --socket "$AUDIO_SOCKET" --fifo "$AUDIO_FIFO" >"$LOG/audio.log" 2>&1 &
  AUDIO_PID=$!
  for _ in $(seq 1 200); do
    [ -S "$AUDIO_SOCKET" ] && [ -p "$AUDIO_FIFO" ] && break
    sleep 0.02
  done
fi
if command -v pulseaudio >/dev/null 2>&1; then
  pulseaudio -n -F /etc/pulse/microos.pa --daemonize=no --exit-idle-time=-1 \
    --disable-shm --log-target=stderr >"$LOG/pulse.log" 2>&1 &
  PULSE_PID=$!
fi
cleanup() {
  kill ${PULSE_PID:-} ${AUDIO_PID:-} ${BRIDGE_PID:-} ${OPENBOX_PID:-} ${PCMANFM_PID:-} "$XVFB_PID" 2>/dev/null || true
}
trap cleanup EXIT INT TERM
# Testing for the socket file is free; starting xset is not (each try is a new
# process), so it only confirms once the socket is there.
wait_for_x() {
  for _ in $(seq 1 1200); do
    if [ -S "/tmp/.X11-unix/X${DISPLAY#:}" ] && xset -display "$DISPLAY" q >/dev/null 2>&1; then return 0; fi
    kill -0 "$XVFB_PID" 2>/dev/null || { cat "$LOG/xvfb.log" >&2 || true; return 1; }
    sleep 0.05
  done
  return 1
}
if ! wait_for_x; then echo "[microos] ERROR: Xvfb $DISPLAY did not become usable" >&2; exit 1; fi
if [ -x /usr/local/bin/microos-resize ]; then
  /usr/local/bin/microos-resize "$DESKTOP_WIDTH" "$DESKTOP_HEIGHT" >"$LOG/resize.log" 2>&1 \
    || echo "[microos] WARN: could not size the desktop to ${DESKTOP_WIDTH}x${DESKTOP_HEIGHT}" >&2
fi
xrdb -merge /root/.Xresources 2>/dev/null || true
xsetroot -solid '#0f131b' -cursor_name left_ptr 2>/dev/null || true
mkdir -p /root/.config/openbox
cat > /root/.config/openbox/menu.xml <<'MENU'
<?xml version="1.0" encoding="UTF-8"?>
<openbox_menu><menu id="root-menu" label="MicroOS">
<item label="Chromium"><action name="Execute"><command>/usr/local/bin/start-browser.sh</command></action></item>
<item label="YouTube"><action name="Execute"><command>/usr/local/bin/microos-youtube</command></action></item>
<item label="Terminal"><action name="Execute"><command>xterm -fa Monospace -fs 10</command></action></item>
<separator/>
<item label="Files"><action name="Execute"><command>pcmanfm</command></action></item>
<item label="Text Editor"><action name="Execute"><command>mousepad</command></action></item>
<item label="Calculator"><action name="Execute"><command>galculator</command></action></item>
<item label="Archive Manager"><action name="Execute"><command>file-roller</command></action></item>
<item label="Image Viewer"><action name="Execute"><command>ristretto</command></action></item>
<item label="Document Viewer"><action name="Execute"><command>evince</command></action></item>
<separator/>
<item label="Blender"><action name="Execute"><command>blender</command></action></item>
<item label="GIMP"><action name="Execute"><command>gimp</command></action></item>
<item label="Inkscape"><action name="Execute"><command>inkscape</command></action></item>
<item label="VLC"><action name="Execute"><command>vlc</command></action></item>
<item label="LibreOffice Writer"><action name="Execute"><command>libreoffice --writer</command></action></item>
<item label="LibreOffice Calc"><action name="Execute"><command>libreoffice --calc</command></action></item>
<separator/>
<item label="Git Cola"><action name="Execute"><command>git-cola</command></action></item>
<item label="Gitg"><action name="Execute"><command>gitg</command></action></item>
<item label="Geany"><action name="Execute"><command>geany</command></action></item>
<item label="SQLite Browser"><action name="Execute"><command>sqlitebrowser</command></action></item>
</menu></openbox_menu>
MENU
DISPLAY="$DISPLAY" openbox --sm-disable >"$LOG/openbox.log" 2>&1 &
OPENBOX_PID=$!
# Draw the real application icons from /root/Desktop. pcmanfm uses the
# hicolor artwork installed by setup.sh, so the X11 desktop matches Launchpad.
mkdir -p /root/.config/pcmanfm/default
cat > /root/.config/pcmanfm/default/pcmanfm.conf <<'PCMANFM'
[desktop]
wallpaper_mode=color
bg_color=#0F131B
show_desktop=1
show_wm_menu=1
PCMANFM
PCMANFM_PID=
if [ ! -x /usr/local/bin/microos-xbridge ]; then
  echo "[microos] ERROR: native X11 bridge is missing" >&2
  exit 1
fi
microos-xbridge --display "$DISPLAY" --socket "$SOCKET" \
  --resize-helper /usr/local/bin/microos-resize >"$LOG/xbridge.log" 2>&1 &
BRIDGE_PID=$!
for _ in $(seq 1 600); do
  [ -S "$SOCKET" ] && break
  kill -0 "$BRIDGE_PID" 2>/dev/null || break
  sleep 0.05
done
if [ ! -S "$SOCKET" ] || ! kill -0 "$BRIDGE_PID" 2>/dev/null; then
  echo "[microos] ERROR: native X11 bridge did not create $SOCKET" >&2
  cat "$LOG/xbridge.log" >&2 || true
  exit 1
fi
write_state

# The session is ready: let a concurrent launch reuse it instead of waiting.
flock -u 9
exec 9>&-

# Opening the browser is opt-in. Doing it on every desktop start spawned a
# fresh Chromium after each restart, and the duplicates ate the phone's RAM.
if [ "${MICROOS_AUTOSTART_CHROME:-0}" = "1" ] && ! pgrep -f 'user-data-dir=/home/microos-browser' >/dev/null 2>&1; then
  /usr/local/bin/start-browser.sh --new-window chrome://newtab/ >"$LOG/chromium.log" 2>&1 &
fi
announce_ready
# Desktop icons are not needed to show an app, so they load after it is up.
if command -v pcmanfm >/dev/null 2>&1; then
  ( sleep 4; exec env DISPLAY="$DISPLAY" pcmanfm --desktop --profile=default --wallpaper-mode=color ) \
    >"$LOG/pcmanfm.log" 2>&1 &
  PCMANFM_PID=$!
fi
if [ -n "${PULSE_PID:-}" ] && [ ! -S /tmp/microos-pulse.sock ]; then
  sleep 3
  [ -S /tmp/microos-pulse.sock ] || echo "[microos] WARN: PulseAudio did not start; inspect $LOG/pulse.log" >&2
fi
while :; do
  if ! kill -0 "$XVFB_PID" 2>/dev/null || ! kill -0 "$OPENBOX_PID" 2>/dev/null; then
    break
  fi
  # A dead bridge alone loses the app's screen; restart it without destroying
  # the X server and every window that is already open.
  if ! kill -0 "$BRIDGE_PID" 2>/dev/null; then
    echo "[microos] WARN: bridge exited; restarting it" >&2
    rm -f "$SOCKET"
    microos-xbridge --display "$DISPLAY" --socket "$SOCKET" \
      --resize-helper /usr/local/bin/microos-resize >>"$LOG/xbridge.log" 2>&1 &
    BRIDGE_PID=$!
    for _ in $(seq 1 80); do
      [ -S "$SOCKET" ] && kill -0 "$BRIDGE_PID" 2>/dev/null && break
      sleep 0.25
    done
    write_state
  fi
  sleep 2
done
rm -f "$STATE"
echo "[microos] ERROR: native X11 process exited; inspect $LOG/*.log" >&2
exit 1
EOF
chmod 755 /root/.microos/start-gui.sh
ln -sf /root/.microos/start-gui.sh /root/.microos/start-desktop.sh

cat > /root/.microos/stop-gui.sh <<'EOF'
#!/usr/bin/env bash
pkill -x microos-audio 2>/dev/null || true
pkill -x pulseaudio 2>/dev/null || true
pkill -x microos-xbridge 2>/dev/null || true
pkill -x openbox 2>/dev/null || true
pkill -x Xvfb 2>/dev/null || true
pkill -9 -f 'user-data-dir=/home/microos-browser' 2>/dev/null || true
pkill -9 -x firefox 2>/dev/null || true
rm -f /tmp/microos-x11.sock /tmp/microos-audio.sock /tmp/microos-audio.pcm /tmp/microos-pulse.sock
rm -f /tmp/.X0-lock /tmp/.X11-unix/X0
echo "[microos] display and audio stopped"
EOF
chmod 755 /root/.microos/stop-gui.sh

# Chromium is launched through the unprivileged ARM64 wrapper above.

# Optional Steam/Box64 feasibility check. This intentionally does not install
# Steam or alter the guest: the Steam Linux client has 32-bit components and
# needs a compatible Box86/Box32 path in addition to Box64.
cat > /usr/local/bin/microos-steam-check <<'STEAMCHECK'
#!/usr/bin/env bash
set -u
echo "MicroOS Steam compatibility check"
echo "Guest architecture: $(dpkg --print-architecture 2>/dev/null || uname -m)"
if command -v box64 >/dev/null 2>&1; then
  echo "Box64: $(box64 --version 2>&1 | head -n 1)"
else
  echo "Box64: not installed"
fi
if command -v box86 >/dev/null 2>&1; then
  echo "Box86: $(box86 --version 2>&1 | head -n 1)"
else
  echo "Box86/Box32: not installed"
fi
echo
echo "Steam package availability:"
apt-cache policy steam 2>/dev/null | sed -n '1,8p' || true
echo
echo "No Steam install was attempted. Do not assume Box64 alone is enough:"
echo "Steam's Linux client includes 32-bit components and Chromium/CEF processes."
echo "A real test also needs compatible 32-bit userspace libraries, graphics"
echo "drivers, and a working display/audio stack. PRoot may impose further limits."
STEAMCHECK
chmod 755 /usr/local/bin/microos-steam-check

# -----------------------------------------------------------------------------
# 12. Trim the image
# -----------------------------------------------------------------------------
stage 98 "Cleaning up"
apt-get autoremove -y >/dev/null 2>&1 || true
apt-get clean >/dev/null 2>&1 || true
rm -rf /var/lib/apt/lists/* /var/cache/apt/archives/*.deb
rm -rf /usr/share/doc/* /usr/share/man/* /usr/share/info/* 2>/dev/null || true
find /usr/share/locale -mindepth 1 -maxdepth 1 \
     ! -name 'en' ! -name 'en_US' ! -name 'C' -exec rm -rf {} + 2>/dev/null || true
rm -f /tmp/opencode-install.sh /tmp/nodesource.sh

printf '[stage] Linux ready\n[progress] 100\n' 
touch /root/.microos/ready
log "setup complete — footprint: $(du -sh / 2>/dev/null | cut -f1)"
exit 0
