#!/usr/bin/env bash
# Opens Chromium exactly the way the Android app does (same PRoot binary, same
# arguments, same Linux image, taken from a released APK) and times it.
#   run.sh BASE_DIR MODE OUT_DIR [URL]
# BASE_DIR holds proot/ and rootfs/. MODE is "trace-all" (PROOT_NO_SECCOMP=1,
# every syscall stops twice), "filtered", or "small-phone" (filtered, with the
# launcher told that the phone has 2 GB). Each run gets its own fresh /tmp.
# An ARM server CPU is several times faster than a phone's: compare the modes
# with each other, not with a phone.
set -uo pipefail
BASE="$(realpath "$1")"; MODE="$2"; URL="${4:-https://www.google.com}"
mkdir -p "$3"; OUT="$(realpath "$3")"
FILTER="$(cd "$(dirname "$0")" && pwd)/android_filter"
GUEST_TMP="$(mktemp -d "$BASE/tmp-$MODE.XXXXXX")"
export DISPLAY=:0
now() { date +%s%3N; }
row() { printf '%s\t%s\t%s\n' "$MODE" "$1" "$2" | tee -a "$OUT/timings.tsv"; }

SECCOMP=()
[ "$MODE" = trace-all ] && SECCOMP=(PROOT_NO_SECCOMP=1)
[ "$MODE" = small-phone ] && SECCOMP=(MICROOS_MEM_KB=1950000)
# Chromium's real memory: shared pages are counted once (PSS).
browser_memory() {
  local pid kb total=0 n=0
  for pid in $(pgrep -f '^/usr/lib/chromium/chromium '); do
    kb=$(awk '/^Pss:/ {print $2}' "/proc/$pid/smaps_rollup" 2>/dev/null)
    [ -n "$kb" ] && total=$((total + kb)) && n=$((n + 1))
  done
  echo "$((total / 1024)) MB in $n processes"
}
GUEST=(env -i PROOT_LOADER="$BASE/proot/loader" PROOT_TMP_DIR="$GUEST_TMP" "${SECCOMP[@]}"
  LD_LIBRARY_PATH="$BASE/proot" HOME=/root TERM=xterm-256color LANG=en_US.UTF-8
  PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin TMPDIR=/tmp
  MICROOS_DESKTOP_GEOMETRY=1280x720
  "$FILTER" "$BASE/proot/proot" --link2symlink -0 -r "$BASE/rootfs" -b /dev -b /proc -b /sys
  -b "$GUEST_TMP:/tmp" -w /root)

timed() { # name command...
  local name="$1" t; shift; t=$(now)
  if timeout 300 "${GUEST[@]}" "$@" >"$OUT/$MODE-$name.log" 2>&1
  then row "$name" "$(( $(now) - t )) ms"
  else row "$name" "FAILED ($?) after $(( $(now) - t )) ms"; tail -n 5 "$OUT/$MODE-$name.log"; fi
}

echo "== $MODE"
timed true /bin/true
timed bash-login /bin/bash -lc true
timed python /usr/bin/python3 -c 'import json, urllib.request'
timed git-200-files /bin/bash -lc 'd=$(mktemp -d) && cd $d && git init -q . && for i in $(seq 200); do echo $i > f$i; done && git add -A && git status --short | wc -l'
timed opencode-version /bin/bash -lc 'opencode --version'
timed claude-version /bin/bash -lc 'claude --version'

# An older image's OpenCode is updated in place, and its screen still opens.
if [ "$MODE" = filtered ]; then
  timed opencode-update /bin/bash -lc 'misty-agent-update opencode --now && opencode --version'
  row opencode-now "$(tail -n 1 "$OUT/$MODE-opencode-update.log")"
  timeout -k 5 90 "${GUEST[@]}" /bin/bash -lc 'cd /root/Projects 2>/dev/null; stty rows 40 cols 100 2>/dev/null; timeout -k 5 45 script -qfc "stty rows 40 cols 100; opencode $(cat ~/.cache/misty-opencode-flags)" /dev/null' </dev/null >"$OUT/$MODE-opencode-screen.log" 2>&1
  if grep -qaE 'Ask anything|ctrl.?\+p|agents' "$OUT/$MODE-opencode-screen.log"; then row opencode-screen opened; else row opencode-screen "NOT opened"; fi
  row prompt "$(printf 'exit\n' | timeout -k 5 30 "${GUEST[@]}" /bin/bash -lc 'script -qc "bash -l" /dev/null' 2>/dev/null | tr -d '\r' | grep -a '%' | head -n 1)"
fi

t0=$(now)
"${GUEST[@]}" /bin/bash -lc /root/.microos/start-desktop.sh >"$OUT/$MODE-desktop.log" 2>&1 &
DESKTOP=$!
for _ in $(seq 1 1200); do [ -S "$GUEST_TMP/microos-x11.sock" ] && break; sleep 0.1; done
if [ -S "$GUEST_TMP/microos-x11.sock" ]; then row desktop-ready "$(( $(now) - t0 )) ms"; else row desktop-ready FAILED; fi

t0=$(now)
"${GUEST[@]}" /bin/bash -lc "/usr/local/bin/microos-browse '$URL'" >"$OUT/$MODE-chromium.log" 2>&1 &
BROWSER=$!
window=
for _ in $(seq 1 1800); do
  for w in $(xdotool search --onlyvisible --class chromium 2>/dev/null); do
    WIDTH=0
    eval "$(xdotool getwindowgeometry --shell "$w" 2>/dev/null | grep -E '^WIDTH=[0-9]+$')"
    if [ "$WIDTH" -ge 400 ]; then window=$w; break 2; fi
  done
  sleep 0.1
done
if [ -n "$window" ]; then row chromium-window "$(( $(now) - t0 )) ms"; else row chromium-window FAILED; fi
import -window root "$OUT/$MODE-window.png" 2>/dev/null
# The page itself: the title stops being a placeholder once it has loaded.
title=
for _ in $(seq 1 900); do
  title="$(xdotool getwindowname "$window" 2>/dev/null)"
  case "$title" in ''|*Untitled*|*'New Tab'*|Chromium|*www.*|*://*) sleep 0.1 ;; *) break ;; esac
done
row chromium-page "$(( $(now) - t0 )) ms [$title]"
sleep 8
row browser-state "$(cat "$GUEST_TMP/.microos/browser.state" 2>/dev/null)"
row memory-one-page "$(browser_memory)"
import -window root "$OUT/$MODE-page.png" 2>/dev/null

# Sound: a page plays a tone; the same socket the Android app plays from must
# carry it. Opening it in the running Chromium also covers "tap Chrome again".
cat >"$GUEST_TMP/tone.html" <<'HTML'
<title>Tone playing</title><body style="background:#246"><script>
const c = new AudioContext(), o = c.createOscillator(), g = c.createGain()
o.frequency.value = 440; g.gain.value = 0.5; o.connect(g).connect(c.destination); o.start(); c.resume()
</script>
HTML
listen() { python3 "$(dirname "$FILTER")/listen.py" "$GUEST_TMP/microos-audio.sock" "$1"; }
row sound-before "$(listen 2)"
"${GUEST[@]}" /bin/bash -lc "/usr/local/bin/microos-browse file:///tmp/tone.html" >"$OUT/$MODE-second-tap.log" 2>&1 &
SECOND=$!
sleep 9
row sound-tone "$(listen 4)"
import -window root "$OUT/$MODE-tone.png" 2>/dev/null
"${GUEST[@]}" /bin/bash -lc "/usr/local/bin/microos-browse 'https://www.youtube.com/watch?v=jNQXAC9IVRw'" >/dev/null 2>&1 &
THIRD=$!
sleep 18
import -window root "$OUT/$MODE-youtube.png" 2>/dev/null
row memory-youtube "$(browser_memory)"
# YouTube asks CI's servers to sign in, so playback is measured on a page of
# our own: an H.264/AAC file, plus which YouTube codecs Chromium can decode.
cat >"$GUEST_TMP/video.html" <<'HTML'
<title>Loading video</title><body style="margin:0;background:#000">
<video id=v autoplay loop width=1100 src="https://www.w3schools.com/html/mov_bbb.mp4"></video><script>
const ok = (t) => MediaSource.isTypeSupported(t) ? 'yes' : 'NO'
const codecs = 'h264 ' + ok('video/mp4; codecs="avc1.640028"') + ', vp9 ' + ok('video/webm; codecs="vp9"') +
  ', av1 ' + ok('video/mp4; codecs="av01.0.05M.08"') + ', opus ' + ok('audio/webm; codecs="opus"')
let start = 0, base = 0
setInterval(() => {
  const q = v.getVideoPlaybackQuality(), n = performance.now() / 1000
  if (!start && v.currentTime > 0) { start = n; base = v.currentTime }
  document.title = `Video ${(v.currentTime - base).toFixed(1)}s in ${(n - start).toFixed(1)}s, ` +
    `${q.totalVideoFrames - q.droppedVideoFrames}/${q.totalVideoFrames} frames, ${codecs}`
}, 500)
</script>
HTML
"${GUEST[@]}" /bin/bash -lc "/usr/local/bin/microos-browse file:///tmp/video.html" >/dev/null 2>&1 &
FOURTH=$!
sleep 14
row video "$(xdotool getwindowname "$(xdotool getactivewindow 2>/dev/null)" 2>/dev/null)"
row sound-video "$(listen 5)"
row memory-four-tabs "$(browser_memory)"
import -window root "$OUT/$MODE-video.png" 2>/dev/null
row chromium-browsers "$(ps -u "$(id -u)" -o args= | grep -E '^/usr/lib/chromium/chromium ' | grep -vc -- '--type=')"
ps -u "$(id -u)" -o pid,ppid,rss,etimes,time,args --sort=-rss | cut -c1-220 >"$OUT/$MODE-processes.txt"
row guest-processes "$(grep -cE 'proot|chromium|Xvfb|openbox|pulseaudio|microos|pcmanfm' "$OUT/$MODE-processes.txt")"
mkdir -p "$OUT/$MODE-logs" && cp "$GUEST_TMP"/.microos/*.log "$OUT/$MODE-logs/" 2>/dev/null
# Chrome killed from outside, as Android does when memory runs out.
pkill -9 -f 'chromium.*user-data-dir=/home/microos-browser' 2>/dev/null
sleep 3
row state-after-kill "$(cat "$GUEST_TMP/.microos/browser.state" 2>/dev/null)"
# End this run's own PRoot sessions and everything they started.
kill -9 "$BROWSER" "$DESKTOP" "$SECOND" "$THIRD" "$FOURTH" 2>/dev/null
pkill -9 -f "$BASE/rootfs" 2>/dev/null
pkill -9 -f user-data-dir=/home/microos-browser 2>/dev/null
pkill -9 -x Xvfb 2>/dev/null
sleep 3
exit 0
