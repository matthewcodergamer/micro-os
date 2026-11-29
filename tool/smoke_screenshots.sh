#!/usr/bin/env bash
# Runs the pre-baked Misty OS Linux image (imported as a container on a
# native ARM64 CI runner) and takes screenshots of real apps: OpenCode and
# Claude Code in a terminal, Chromium with the GitHub extension, YouTube and
# Blender. This proves the binaries in the shipped image start and draw on
# ARM64 Linux; it is not a test on a phone (no PRoot, no Android X bridge).
#
# Usage (from build-android.yml):
#   docker run -v tool/smoke_screenshots.sh:/smoke.sh:ro -v out:/out IMAGE bash /smoke.sh
set -uo pipefail
export HOME=/root
export PATH="/root/.opencode/bin:/root/.local/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"
export DEBIAN_FRONTEND=noninteractive
export LANG=C.UTF-8
export COLORTERM=truecolor
OUT=/out
mkdir -p "$OUT"
cd /root
log() { printf '==> %s\n' "$*" | tee -a "$OUT/smoke.log"; }

# The image archive stores every file as root:root (Android's PRoot does not
# care). A real container does: give the browser user its home back and make
# /tmp shared again, as they are on the phone.
chmod 1777 /tmp 2>/dev/null || true
chown -R microos-browser:microos-browser /home/microos-browser 2>/dev/null || true

log "Installing screenshot tools in this throwaway container (not shipped)"
APT=(-o APT::Sandbox::User=root -o Acquire::Retries=3)
if ! { apt-get "${APT[@]}" update -q && apt-get "${APT[@]}" install -y -q --no-install-recommends \
    imagemagick xterm fonts-dejavu-core x11-apps; } >>"$OUT/apt.log" 2>&1; then
  log "WARNING: could not install screenshot tools (see apt.log); using the X11 bridge for screenshots"
  tail -n 15 "$OUT/apt.log" | tee -a "$OUT/smoke.log"
fi

{
  echo "image-version: $(cat /root/.microos/image-version 2>/dev/null)"
  echo "opencode: $(timeout 30 opencode --version 2>&1 | head -n 1)"
  echo "claude: $(timeout 60 claude --version 2>&1 | head -n 1)"
  echo "chromium: $(timeout 30 chromium --version 2>&1 | head -n 1)"
  echo "blender: $(timeout 60 blender --version 2>/dev/null | head -n 1)"
  echo "node: $(node --version 2>&1)"
  echo "gh: $(gh --version 2>&1 | head -n 1)"
} | tee "$OUT/versions.txt"

Xvfb :99 -screen 0 1280x800x24 -nolisten tcp -ac >"$OUT/xvfb.log" 2>&1 &
export DISPLAY=:99
for _ in $(seq 1 40); do xset q >/dev/null 2>&1 && break; sleep 0.25; done
openbox --sm-disable >"$OUT/openbox.log" 2>&1 &
sleep 1
xsetroot -solid '#3b6ea5' 2>/dev/null || true

# Fallback screenshots: Misty's own X11 bridge (in the image) streams JPEG
# frames of the display; keep the first full-screen frame.
BRIDGE_SOCKET=/tmp/microos-smoke-bridge.sock
bridge_shot() {
  if [ ! -S "$BRIDGE_SOCKET" ]; then
    /usr/local/bin/microos-xbridge --display :99 --socket "$BRIDGE_SOCKET" >>"$OUT/bridge.log" 2>&1 &
    sleep 2
  fi
  python3 - "$BRIDGE_SOCKET" "$OUT/$1.jpg" <<'PY'
import socket, struct, sys, time
path, out = sys.argv[1], sys.argv[2]
client = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
client.settimeout(10)
client.connect(path)
def receive(size):
    data = b""
    while len(data) < size:
        chunk = client.recv(size - len(data))
        if not chunk:
            raise EOFError
        data += chunk
    return data
kind, _, _, length = struct.unpack(">BBHI", receive(8))
hello = receive(length)
screen = struct.unpack(">HH", hello[6:10])
deadline = time.time() + 8
while time.time() < deadline:
    kind, _, _, length = struct.unpack(">BBHI", receive(8))
    body = receive(length)
    if kind == 4:
        x, y, w, h = struct.unpack(">HHHH", body[:8])
        if (x, y, w, h) == (0, 0) + screen:
            open(out, "wb").write(body[8:])
            break
else:
    raise SystemExit("no full-screen frame from the bridge")
PY
}

shot() {
  if command -v import >/dev/null 2>&1; then
    import -window root "$OUT/$1.png" 2>>"$OUT/smoke.log" && log "screenshot $1" && return
  fi
  bridge_shot "$1" 2>>"$OUT/smoke.log" && log "screenshot $1 (bridge)" || log "WARNING: screenshot $1 failed"
}

wait_window() { # class, seconds
  for _ in $(seq 1 $(( $2 * 4 ))); do
    xdotool search --onlyvisible --class "$1" >/dev/null 2>&1 && return 0
    sleep 0.25
  done
  log "WARNING: no visible '$1' window after $2 s"
  return 1
}

terminal() { # name, seconds to wait, command...
  local name="$1" wait="$2"
  shift 2
  command -v xterm >/dev/null 2>&1 || { log "WARNING: xterm missing; skipping $name"; return; }
  xterm -geometry 140x41+0+0 -bg white -fg black -cr '#7f7f7f' \
    -fa 'DejaVu Sans Mono' -fs 11 -xrm 'XTerm*termName: xterm-256color' \
    -title "$name" -e "$@" &
  local pid=$!
  wait_window xterm 15
  sleep "$wait"
  shot "$name"
  kill "$pid" 2>/dev/null
  sleep 1
}

log "OpenCode"
terminal 01-opencode 15 opencode /root

log "Claude Code"
terminal 02-claude-code 12 claude

log "Chromium with the GitHub extension"
MICROOS_DISABLE_GPU=1 /usr/local/bin/start-browser.sh \
  https://github.com/matthewcodergamer/micro-os >"$OUT/chromium.log" 2>&1 &
if ! wait_window 'chromium|Chromium' 60; then
  tail -n 40 "$OUT/chromium.log" | tee -a "$OUT/smoke.log"
fi
sleep 15
shot 03-chrome-github
# Alt+Shift+G is the extension's "open panel" shortcut.
xdotool key --clearmodifiers alt+shift+g 2>>"$OUT/smoke.log"
sleep 3
shot 04-github-extension

log "YouTube"
xdotool key Escape 2>/dev/null
MICROOS_DISABLE_GPU=1 /usr/local/bin/start-browser.sh \
  'https://www.youtube.com/watch?v=aqz-KE-bpKQ' >>"$OUT/chromium.log" 2>&1 &
sleep 30
shot 05-youtube
sleep 8
shot 06-youtube-later
/usr/local/bin/microos-browser-control window-close >/dev/null 2>&1 || true
pkill -u microos-browser -f '[c]hromium' 2>/dev/null || true
sleep 2

log "Blender"
blender >"$OUT/blender.log" 2>&1 &
BLENDER_PID=$!
wait_window Blender 90
sleep 20
shot 07-blender
kill "$BLENDER_PID" 2>/dev/null || true

ls -la "$OUT" | tee -a "$OUT/smoke.log"
