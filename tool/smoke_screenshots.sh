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

log "Installing screenshot tools in this throwaway container (not shipped)"
apt-get update -qq >/dev/null 2>&1
apt-get install -y -qq --no-install-recommends imagemagick xterm fonts-dejavu-core >/dev/null 2>&1 \
  || log "WARNING: could not install screenshot tools"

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

shot() {
  import -window root "$OUT/$1.png" 2>>"$OUT/smoke.log" && log "screenshot $1"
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
wait_window 'chromium|Chromium' 40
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
