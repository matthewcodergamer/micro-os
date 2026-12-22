#!/usr/bin/env bash
# Build a fully provisioned Ubuntu ARM64 guest on the CI runner.
# Runs on a native ARM64 GitHub Actions runner; Docker executes ARM64 natively.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT_DIR="$ROOT/assets/rootfs"
# The image ships in this many parts, unpacked in parallel on the phone.
PARTS="${MICROOS_ROOTFS_PARTS:-4}"
TMP="$(mktemp -d)"
NAME="microos-rootfs-prebake-$GITHUB_RUN_ID"
trap 'docker rm -f "$NAME" >/dev/null 2>&1 || true; rm -rf "$TMP"' EXIT

mkdir -p "$OUT_DIR"
rm -f "$OUT_DIR"/rootfs.tar.zst "$OUT_DIR"/rootfs.part*.tar.zst "$OUT_DIR"/rootfs.parts
command -v zstd >/dev/null 2>&1 || {
  echo "zstd is required on the ARM64 build runner" >&2
  exit 1
}

echo "==> Provisioning Ubuntu 24.04 ARM64 in Docker"
docker run --platform linux/arm64 --name "$NAME" \
  -v "$ROOT/tool/setup.sh:/tmp/microos-setup.sh:ro" \
  -v "$ROOT/tool/x11_bridge.c:/tmp/microos-x11-bridge.c:ro" \
  -v "$ROOT/tool/audio_bridge.c:/tmp/microos-audio-bridge.c:ro" \
  -v "$ROOT/assets/icons/linux:/tmp/microos-icons:ro" \
  -v "$ROOT/tool/browser-extensions:/tmp/microos-extensions:ro" \
  ubuntu:24.04 /bin/bash -lc '
    set -euo pipefail
    export DEBIAN_FRONTEND=noninteractive
    mkdir -p /root/.microos /root/.microos/icons
    cp /tmp/microos-setup.sh /root/.microos/setup.sh
    cp /tmp/microos-x11-bridge.c /root/.microos/x11_bridge.c
    cp /tmp/microos-audio-bridge.c /root/.microos/audio_bridge.c
    cp /tmp/microos-icons/*.png /root/.microos/icons/
    cp -r /tmp/microos-extensions /root/.microos/extensions
    chmod 755 /root/.microos/setup.sh
    bash /root/.microos/setup.sh
    test -x /usr/local/bin/microos-xbridge
    test -x /usr/local/bin/microos-audio
    ldd /usr/local/bin/microos-xbridge | grep -q libXdamage
    ldd /usr/local/bin/microos-xbridge | grep -q libjpeg
    test -f /etc/pulse/microos.pa
    grep -q 'module-pipe-sink' /etc/pulse/microos.pa

    echo "==> Installing Hugging Face CLI in an isolated Python environment"
    python3 -m venv /opt/huggingface-cli
    /opt/huggingface-cli/bin/pip install --no-cache-dir --upgrade "huggingface_hub[cli]"
    ln -sfn /opt/huggingface-cli/bin/hf /usr/local/bin/hf
    if [ -x /opt/huggingface-cli/bin/huggingface-cli ]; then
      ln -sfn /opt/huggingface-cli/bin/huggingface-cli /usr/local/bin/huggingface-cli
    fi
    hf --help >/dev/null
    command -v hf
    # Credentials are supplied to guest processes via HF_TOKEN from Android
    # secure storage. Do not persist access tokens in the rootfs or shell files.

    echo "==> Verifying the pre-baked developer workstation"
    for tool in git gh hf python3 node npm rustc cargo java javac jar unzip zip microos-jar microos-run xdotool xprop blender gimp inkscape vlc mpv git-cola gitg pcmanfm mousepad galculator file-roller libreoffice geany sqlitebrowser; do
      command -v "$tool" >/dev/null 2>&1 || {
        echo "Required pre-baked tool is missing: $tool" >&2
        exit 1
      }
      printf "%-10s %s\\n" "$tool" "$(command -v "$tool")"
    done
    if command -v opencode >/dev/null 2>&1; then
      OPENCODE_BIN="$(command -v opencode)"
    elif [ -x /root/.opencode/bin/opencode ]; then
      OPENCODE_BIN=/root/.opencode/bin/opencode
    else
      echo "OpenCode is missing from the pre-baked image" >&2
      exit 1
    fi
    timeout 30 "$OPENCODE_BIN" --version

    # Claude Code is pre-installed like OpenCode. If the native installer
    # could not run during setup, fall back to the npm package here (on the
    # build machine, where npm memory use does not matter).
    CLAUDE_BIN="$(command -v claude || true)"
    [ -n "$CLAUDE_BIN" ] || CLAUDE_BIN=/root/.local/bin/claude
    if [ ! -x "$CLAUDE_BIN" ]; then
      echo "==> Native Claude Code install unavailable; installing the npm package"
      npm install --global @anthropic-ai/claude-code
      CLAUDE_BIN="$(command -v claude)"
    fi
    timeout 60 "$CLAUDE_BIN" --version

    test -f /usr/local/share/microos/extensions/github/manifest.json
    grep -q -- "--load-extension" /usr/local/bin/start-browser.sh
    python3 -c "import zipfile, json, pathlib"

    echo "==> Installing qBittorrent-nox headless torrent engine"
    # setup.sh removes APT indexes during its cleanup; refresh them before
    # installing this additional package in the pre-bake stage.
    apt-get update -y
    apt-get install -y --no-install-recommends qbittorrent-nox
    command -v qbittorrent-nox
    install -d -m 700 /root/.config/qBittorrent /mnt/android/Download
    cat > /root/.config/qBittorrent/qBittorrent.conf <<'QBTCONF'
[Preferences]
WebUI\Address=127.0.0.1
WebUI\Port=8080
WebUI\LocalHostAuth=false
WebUI\CSRFProtection=false
Downloads\SavePath=/mnt/android/Download/
Downloads\TempPath=/mnt/android/Download/.incomplete/
Downloads\TempPathEnabled=true
QBTCONF
    cat > /root/.microos/start-torrent.sh <<'TORRENT'
#!/usr/bin/env bash
set -euo pipefail
mkdir -p /root/.config/qBittorrent /mnt/android/Download/.incomplete
if (echo >/dev/tcp/127.0.0.1/8080) >/dev/null 2>&1; then exit 0; fi
if pgrep -x qbittorrent-nox >/dev/null 2>&1; then exit 0; fi
nohup setsid qbittorrent-nox --confirm-legal-notice --webui-port=8080 \
  </dev/null >/tmp/microos-qbittorrent.log 2>&1 &
echo "[microos] qBittorrent-nox started on 127.0.0.1:8080"
TORRENT
    chmod 755 /root/.microos/start-torrent.sh

    echo "==> Preparing the unified phone Downloads directory"
    install -d -m 0775 /mnt/android/Download
    ln -sfn /mnt/android/Download /root/Downloads
    test -L /root/Downloads
    test "$(readlink /root/Downloads)" = /mnt/android/Download

    echo "==> Verifying the native audio handshake"
    /usr/local/bin/microos-audio --socket /tmp/microos-audio-smoke.sock \
      --fifo /tmp/microos-audio-smoke.pcm >/tmp/microos-audio-smoke.log 2>&1 &
    AUDIO_SMOKE_PID=$!
    python3 - <<'PYAUDIO'
import os, socket, struct, time
path = "/tmp/microos-audio-smoke.sock"
for _ in range(50):
    if os.path.exists(path):
        break
    time.sleep(0.1)
else:
    raise SystemExit("audio bridge did not create its socket")
client = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
client.settimeout(3)
client.connect(path)
header = b""
while len(header) < 8:
    header += client.recv(8 - len(header))
message_type, _, _, length = struct.unpack(">BBHI", header)
payload = b""
while len(payload) < length:
    payload += client.recv(length - len(payload))
assert message_type == 5 and payload[:4] == b"MXAU", (message_type, payload)
assert struct.unpack(">H", payload[4:6])[0] == 1
assert struct.unpack(">H", payload[6:8])[0] == 48000
assert payload[8] == 2 and payload[9] == 16
print("native audio bridge handshake passed")
PYAUDIO
    kill "$AUDIO_SMOKE_PID" 2>/dev/null || true
    wait "$AUDIO_SMOKE_PID" 2>/dev/null || true
    rm -f /tmp/microos-audio-smoke.sock /tmp/microos-audio-smoke.pcm /tmp/microos-audio-smoke.log

    echo "==> Installing Playwright and its headless Chromium runtime"
    npm install --global playwright
    PLAYWRIGHT_BROWSERS_PATH=/opt/ms-playwright playwright install chromium --with-deps
    PLAYWRIGHT_NODE_MODULES="$(npm root -g)"
    ln -sfn "$PLAYWRIGHT_NODE_MODULES" /opt/node-global
    cat > /etc/profile.d/microos-playwright.sh <<'PLAYWRIGHT_ENV'
export PLAYWRIGHT_BROWSERS_PATH=/opt/ms-playwright
export NODE_PATH=/opt/node-global
PLAYWRIGHT_ENV
    chmod 0644 /etc/profile.d/microos-playwright.sh
    PLAYWRIGHT_BROWSERS_PATH=/opt/ms-playwright NODE_PATH="$PLAYWRIGHT_NODE_MODULES" node <<PLAYWRIGHT_SMOKE
const { chromium } = require("playwright");
(async () => {
  const browser = await chromium.launch({ headless: true, args: ["--no-sandbox"] });
  const page = await browser.newPage();
  await page.setContent("<title>MicroOS Playwright</title><h1>Headless automation ready</h1>");
  if (!(await page.title()).includes("Playwright")) throw new Error("Playwright page title mismatch");
  await page.screenshot({ path: "/tmp/microos-playwright-smoke.png" });
  await browser.close();
})().catch(error => { console.error(error); process.exit(1); });
PLAYWRIGHT_SMOKE
    test -s /tmp/microos-playwright-smoke.png
    rm -f /tmp/microos-playwright-smoke.png

    echo "==> Installing native ARM64 Chromium from the Xtradeb .deb PPA (no Snap)"
    apt-get update -y
    apt-get install -y --no-install-recommends software-properties-common ca-certificates
    add-apt-repository -y ppa:xtradeb/apps
    apt-get update -y
    apt-get install -y --no-install-recommends chromium libgbm1 libx11-xcb1 libnss3 libasound2t64 libatk1.0-0t64 libatk-bridge2.0-0t64 libcups2t64 libdrm2 libxkbcommon0 libwayland-client0 libegl1 libgl1
    CHROMIUM_BIN="$(command -v chromium)"
    CHROMIUM_REAL=/usr/lib/chromium/chromium
    test -x "$CHROMIUM_REAL"
    file "$CHROMIUM_REAL" | grep -Eqi "ARM aarch64|ARM64"
    if ldd "$CHROMIUM_REAL" 2>&1 | tee /tmp/chromium-ldd.txt | grep -q "not found"; then cat /tmp/chromium-ldd.txt >&2; exit 1; fi
    "$CHROMIUM_BIN" --version
    runuser -u microos-browser -- env HOME=/home/microos-browser timeout 90 "$CHROMIUM_BIN" --headless --no-sandbox --disable-gpu --disable-dev-shm-usage --no-first-run --dump-dom "data:text/html,<title>MicroOS Chromium smoke test</title><h1>Chromium is ready</h1>" > /tmp/microos-chromium-smoke.html
    grep -q "Chromium is ready" /tmp/microos-chromium-smoke.html
    echo "==> Chromium ARM64 startup and DOM rendering test passed"

    echo "==> Installing the Playwright MCP server used by OpenCode"
    npm install --global @playwright/mcp
    PLAYWRIGHT_MCP_BIN="$(command -v playwright-mcp)"
    test -n "$PLAYWRIGHT_MCP_BIN"
    # The npm global prefix is normally /usr/local, so the binary is already at
    # the path used by the OpenCode config. Only link when npm chose /usr.
    if [ "$PLAYWRIGHT_MCP_BIN" != "/usr/local/bin/playwright-mcp" ]; then
      ln -sfn "$PLAYWRIGHT_MCP_BIN" /usr/local/bin/playwright-mcp
    fi
    test -x /usr/local/bin/playwright-mcp
    timeout 30 /usr/local/bin/playwright-mcp --help >/tmp/microos-playwright-mcp-help.txt
    grep -qi "playwright" /tmp/microos-playwright-mcp-help.txt
    test -f /root/.config/opencode/opencode.json
    grep -q 'playwright-mcp' /root/.config/opencode/opencode.json
    echo "==> OpenCode headless Chromium automation is configured"

    # Exercise the actual Linux desktop browser window, not only headless DOM
    # rendering. This runs the same launcher used by the Android PRoot guest.
    echo "==> Testing native Chromium X11 window, tabs and mobile control helper"
    # Initialize every PID before starting background processes so strict
    # nounset mode can safely handle early startup failures.
    MICROOS_XVFB_PID=""
    MICROOS_OPENBOX_PID=""
    MICROOS_BROWSER_PID=""
    cleanup_x11_smoke() {
      [ -z "${MICROOS_BROWSER_PID:-}" ] || kill "$MICROOS_BROWSER_PID" 2>/dev/null || true
      [ -z "${MICROOS_OPENBOX_PID:-}" ] || kill "$MICROOS_OPENBOX_PID" 2>/dev/null || true
      [ -z "${MICROOS_XVFB_PID:-}" ] || kill "$MICROOS_XVFB_PID" 2>/dev/null || true
      pkill -u microos-browser -f '[c]hromium' 2>/dev/null || true
    }
    trap cleanup_x11_smoke EXIT
    Xvfb :99 -screen 0 1280x800x24 -nolisten tcp -ac >/tmp/microos-xvfb.log 2>&1 &
    MICROOS_XVFB_PID=$!
    export DISPLAY=:99
    for attempt in $(seq 1 40); do
      if xset -display :99 q >/dev/null 2>&1; then break; fi
      sleep 0.25
    done
    xset -display :99 q >/dev/null
    # DISPLAY is already :99; Openbox has no --display command-line option.
    # Create the log before launch so diagnostics remain available even if
    # Openbox exits before writing anything. Some builds may fork/replace the
    # launcher process, so the EWMH handshake—not the original PID—is the
    # authoritative readiness check.
    : > /tmp/microos-openbox.log
    openbox --sm-disable >/tmp/microos-openbox.log 2>&1 &
    MICROOS_OPENBOX_PID=$!
    WM_READY=0
    for attempt in $(seq 1 40); do
      if xprop -root _NET_SUPPORTING_WM_CHECK 2>/dev/null | grep -q "window id"; then
        WM_READY=1
        break
      fi
      sleep 0.25
    done
    if [ "$WM_READY" -ne 1 ]; then
      echo "Openbox did not publish the EWMH window-manager handshake" >&2
      cat /tmp/microos-openbox.log >&2 || true
      exit 1
    fi
    MICROOS_DISABLE_GPU=1 timeout 45 /usr/local/bin/start-browser.sh about:blank >/tmp/microos-chromium-x11.log 2>&1 &
    MICROOS_BROWSER_PID=$!
    WINDOW_ID=""
    for attempt in $(seq 1 100); do
      WINDOW_ID="$(xdotool search --onlyvisible --class "chromium|Chromium" 2>/dev/null | tail -n 1 || true)"
      if [ -n "$WINDOW_ID" ]; then break; fi
      if [ -z "${MICROOS_BROWSER_PID:-}" ] || ! kill -0 "$MICROOS_BROWSER_PID" 2>/dev/null; then break; fi
      sleep 0.25
    done
    if [ -z "$WINDOW_ID" ]; then
      cat /tmp/microos-chromium-x11.log >&2 || true
      echo "Chromium X11 window did not appear within 25 seconds" >&2
      cat /tmp/microos-xvfb.log /tmp/microos-openbox.log >&2 || true
      exit 1
    fi
    /usr/local/bin/microos-browser-control new-tab
    /usr/local/bin/microos-browser-control focus-address
    /usr/local/bin/microos-browser-control bookmarks
    sleep 0.5
    GEOMETRY="$(xdotool getwindowgeometry --shell "$WINDOW_ID")"
    WIDTH="$(printf "%s\n" "$GEOMETRY" | sed -n "s/^WIDTH=//p")"
    HEIGHT="$(printf "%s\n" "$GEOMETRY" | sed -n "s/^HEIGHT=//p")"
    if [ "${WIDTH:-0}" -lt 1000 ] || [ "${HEIGHT:-0}" -lt 600 ]; then
      echo "Chromium X11 window did not maximize: $GEOMETRY" >&2
      cat /tmp/microos-chromium-x11.log >&2 || true
      kill -9 "${MICROOS_BROWSER_PID:-}" "${MICROOS_OPENBOX_PID:-}" "${MICROOS_XVFB_PID:-}" 2>/dev/null || true
      exit 1
    fi
    echo "==> Native Chromium window verified: ${WIDTH}x${HEIGHT}"
    /usr/local/bin/microos-browser-control window-close || true
    wait "$MICROOS_BROWSER_PID" 2>/dev/null || true
    MICROOS_BROWSER_PID=""

    echo "==> Testing the native X11 bridge and JPEG frame stream"
    BRIDGE_SOCKET=/tmp/microos-bridge-smoke.sock
    BRIDGE_SMOKE_PID=""
    rm -f "$BRIDGE_SOCKET"
    /usr/local/bin/microos-xbridge --display :99 --socket "$BRIDGE_SOCKET" \
      >/tmp/microos-bridge-smoke.log 2>&1 &
    BRIDGE_SMOKE_PID=$!
    python3 - <<'PYBRIDGE'
import os, socket, struct, time
path = "/tmp/microos-bridge-smoke.sock"
for _ in range(60):
    if os.path.exists(path):
        break
    time.sleep(0.1)
else:
    raise SystemExit("native X11 bridge did not create its socket")
client = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
client.settimeout(5)
client.connect(path)
def receive(size):
    data = b""
    while len(data) < size:
        chunk = client.recv(size - len(data))
        if not chunk:
            raise EOFError
        data += chunk
    return data
header = receive(8)
message_type, _, _, length = struct.unpack(">BBHI", header)
payload = receive(length)
assert message_type == 5 and payload[:4] == b"MX11", (message_type, payload[:8])
assert struct.unpack(">H", payload[4:6])[0] == 1
print("native X11 bridge handshake", struct.unpack(">HH", payload[6:10]))
saw_jpeg = False
deadline = time.time() + 5
while time.time() < deadline and not saw_jpeg:
    header = receive(8)
    message_type, _, _, length = struct.unpack(">BBHI", header)
    body = receive(length)
    if message_type == 4:
        x, y, width, height = struct.unpack(">HHHH", body[:8])
        assert width > 0 and height > 0 and body[8:10] == b"\xff\xd8"
        print("native X11 JPEG frame", x, y, width, height, "bytes", length - 8)
        saw_jpeg = True
assert saw_jpeg, "native X11 bridge never produced a JPEG frame"

# The desktop follows the Android window: RESIZE must re-announce the screen.
def resize_and_wait(width, height):
    client.sendall(struct.pack(">BBHI", 21, 0, 0, 4) + struct.pack(">HH", width, height))
    deadline = time.time() + 8
    while time.time() < deadline:
        header = receive(8)
        message_type, _, _, length = struct.unpack(">BBHI", header)
        body = receive(length)
        if message_type == 5:
            size = struct.unpack(">HH", body[6:10])
            if size == (width, height):
                print("native X11 bridge resized to", size)
                return
    raise SystemExit(f"native X11 bridge did not resize to {width}x{height}")
resize_and_wait(960, 600)
resize_and_wait(1280, 800)
client.close()
PYBRIDGE
    kill -9 "$BRIDGE_SMOKE_PID" 2>/dev/null || true
    wait "$BRIDGE_SMOKE_PID" 2>/dev/null || true
    rm -f "$BRIDGE_SOCKET" /tmp/microos-bridge-smoke.log

    cleanup_x11_smoke
    trap - EXIT

    echo "==> Installing offline OCR (Tesseract)"
    apt-get install -y --no-install-recommends tesseract-ocr tesseract-ocr-eng
    tesseract --version | head -n 1
    tesseract --list-langs 2>/dev/null | grep -qx eng
    echo "==> Tesseract English text recognition ready"

    echo "==> Installing official Mozilla Firefox ARM64"
    apt-get update -y
    apt-get install -y --no-install-recommends \
      libgtk-3-0t64 libdbus-glib-1-2 libxt6 libx11-xcb1 \
      libasound2t64 libpulse0 libnss3 libxcomposite1 libxdamage1 \
      libxrandr2 libgbm1 libxss1 libatk1.0-0t64 libatk-bridge2.0-0t64 \
      libcups2t64 libdrm2 libxkbcommon0 libwayland-client0 libegl1 \
      libgl1 libpango-1.0-0 libcairo2

    curl -fL --retry 3 --connect-timeout 20 \
      "https://download.mozilla.org/?lang=en-US&os=linux64-aarch64&product=firefox-latest-ssl" \
      -o /tmp/firefox.tar.xz
    tar -tJf /tmp/firefox.tar.xz > /tmp/firefox-archive.list
    grep -qx "firefox/firefox" /tmp/firefox-archive.list
    rm -f /tmp/firefox-archive.list
    mkdir -p /opt
    tar -xJf /tmp/firefox.tar.xz -C /opt
    ln -sf /opt/firefox/firefox /usr/local/bin/firefox
    test -x /usr/local/bin/microos-app
    bash -n /usr/local/bin/microos-app /usr/local/bin/start-browser.sh /usr/local/bin/start-firefox.sh /usr/local/bin/microos-browse /usr/local/bin/microos-browser-control
    test -x /usr/local/bin/start-firefox.sh
    # The shell launcher is a script; verify the actual ARM64 ELF binary.
    test -x /opt/firefox/firefox-bin
    file /opt/firefox/firefox-bin | grep -Eqi "ARM aarch64|ARM64"
    if ldd /opt/firefox/firefox-bin 2>&1 | tee /tmp/firefox-ldd.txt | grep -q "not found"; then
      echo "Firefox has unresolved shared-library dependencies:" >&2
      cat /tmp/firefox-ldd.txt >&2
      exit 1
    fi
    /opt/firefox/firefox --version

    # Firefox refuses to start as root. Exercise the same unprivileged account
    # and headless Gecko startup path used by MicroOS before shipping the image.
    id microos-browser
    BROWSER_HOME=/home/microos-browser
    # Let Firefox create its own default profile. Passing --profile to the
    # Mozilla launcher in this container produced a false "profile folder"
    # failure even when the directory existed.
    install -d -o microos-browser -g microos-browser -m 700 \
      "$BROWSER_HOME" "$BROWSER_HOME/.mozilla" "$BROWSER_HOME/.cache"
    runuser -u microos-browser -- env \
      HOME="$BROWSER_HOME" \
      MOZ_DISABLE_CONTENT_SANDBOX=1 \
      MOZ_DISABLE_GMP_SANDBOX=1 \
      timeout 90 /opt/firefox/firefox --headless --no-remote \
        --screenshot /tmp/microos-firefox-smoke.png \
        "data:text/html,<title>MicroOS Firefox smoke test</title><h1>Firefox is ready</h1>"
    test -s /tmp/microos-firefox-smoke.png
    echo "==> Firefox ARM64 headless startup and rendering test passed"
    # Keep the browser home in the exported rootfs; the runtime launcher expects
    # this path to exist and will repair ownership before starting Firefox.
    rm -rf "$BROWSER_HOME/.mozilla" "$BROWSER_HOME/.cache"
    install -d -o microos-browser -g microos-browser -m 700 "$BROWSER_HOME"
    rm -f /tmp/microos-firefox-smoke.png /tmp/firefox-ldd.txt

    rm -f /tmp/firefox.tar.xz /tmp/chromium-ldd.txt /tmp/microos-chromium-smoke.html \
      /tmp/microos-playwright-mcp-help.txt
    rm -f /root/.microos/setup.sh /root/.microos/x11_bridge.c /root/.microos/audio_bridge.c
    apt-get clean
    rm -rf /var/lib/apt/lists/* /var/cache/apt/archives/*.deb
    # The smoke tests above ran Chromium; never ship their profile lock (it
    # names this build container, and Chromium would refuse to start on the
    # phone with "profile in use on another computer").
    rm -f /home/microos-browser/.config/chromium/Singleton*
    printf "22\n" > /root/.microos/image-version
    touch /root/.microos/ready
    echo "==> Pre-baked guest ready"
  '

echo "==> Exporting the prepared root filesystem"
docker export "$NAME" -o "$TMP/rootfs.tar"
mkdir -p "$TMP/rootfs"
tar -xf "$TMP/rootfs.tar" -C "$TMP/rootfs"

# Android's toybox tar handles relative symlinks reliably. Convert absolute
# Linux guest symlinks to equivalent relative links before creating the asset.
python3 - "$TMP/rootfs" <<'PY'
import os, posixpath, sys
root = os.path.abspath(sys.argv[1])
for current, dirs, files in os.walk(root, topdown=True, followlinks=False):
    for name in dirs + files:
        path = os.path.join(current, name)
        if not os.path.islink(path):
            continue
        target = os.readlink(path)
        if target.startswith("/"):
            rel_path = os.path.relpath(path, root).replace(os.sep, "/")
            relative = posixpath.relpath(
                posixpath.normpath(target.lstrip("/")),
                posixpath.dirname(rel_path) or ".",
            )
            os.unlink(path)
            os.symlink(relative, path)
PY

# Every directory must stay writable and searchable by its owner: on the phone
# the parts unpack in parallel, so one part may need to create files inside a
# directory whose own entry (with its final mode) came from another part. In
# PRoot the guest's "root" is the app's user, so 0555 directories only got in
# the way anyway.
find "$TMP/rootfs" -type d ! -perm -u=rwx -exec chmod u+rwx {} +

# Split into balanced, self-contained parts (tool/split_rootfs.py): ordinary
# files instead of hard-link records, numeric root ownership, zstd -10.
python3 "$ROOT/tool/split_rootfs.py" "$TMP/rootfs" "$OUT_DIR" "$PARTS"

TOTAL=0
: > "$TMP/rootfs-archive.list"
while read -r part size; do
  zstd -t "$OUT_DIR/$part"
  test "$(zstd -dc "$OUT_DIR/$part" | wc -c | tr -d '[:space:]')" = "$size"
  zstd -dc "$OUT_DIR/$part" | tar -tf - >> "$TMP/rootfs-archive.list"
  TOTAL=$((TOTAL + size))
done < "$OUT_DIR/rootfs.parts"
# Total uncompressed size, kept for older readers and the size checks.
echo "$TOTAL" > "$OUT_DIR/rootfs.tar.size"
test "$(cat "$OUT_DIR/rootfs.tar.size")" -gt 0
require_archive_path() {
  local expected="$1"
  if ! grep -qE "^(\\./)?${expected}(/)?$" "$TMP/rootfs-archive.list"; then
    echo "ERROR: exported rootfs is missing required path: ${expected}" >&2
    echo "Archive entries matching the expected basename:" >&2
    grep -F "$(basename "$expected")" "$TMP/rootfs-archive.list" | head -n 30 >&2 || true
    exit 1
  fi
}
# Keep this list in sync with the APK workflow's transfer validation.
require_archive_path 'root/\.microos/ready'
require_archive_path 'root/\.microos/image-version'
require_archive_path 'usr/bin/chromium'
require_archive_path 'usr/lib/chromium/chromium'
require_archive_path 'usr/local/bin/start-browser.sh'
require_archive_path 'usr/local/bin/microos-browser-control'
require_archive_path 'usr/bin/xdotool'
require_archive_path 'root/.microos/start-desktop.sh'
require_archive_path 'usr/local/bin/microos-xbridge'
require_archive_path 'usr/local/bin/microos-audio'
require_archive_path 'usr/local/bin/chrome'
require_archive_path 'usr/local/bin/microos-chrome-headless'
require_archive_path 'usr/local/bin/microos-youtube'
require_archive_path 'usr/local/bin/playwright-mcp'
require_archive_path 'root/\.config/opencode/opencode.json'
require_archive_path 'etc/pulse/microos.pa'
require_archive_path 'usr/bin/blender'
require_archive_path 'usr/bin/gimp'
require_archive_path 'usr/bin/git-cola'
require_archive_path 'usr/bin/pcmanfm'
require_archive_path 'usr/bin/libreoffice'
require_archive_path 'opt/firefox/firefox'
require_archive_path 'opt/firefox/firefox-bin'
require_archive_path 'opt/ms-playwright'
require_archive_path 'opt/huggingface-cli'
require_archive_path 'opt/node-global'
require_archive_path 'root/Downloads'
require_archive_path 'etc/profile.d/microos-playwright.sh'
require_archive_path 'usr/local/bin/microos-browse'
require_archive_path 'usr/local/bin/microos-jar'
require_archive_path 'usr/local/bin/microos-run'
require_archive_path 'root/.opencode/bin/opencode'
require_archive_path '(root/\.local/bin|usr/bin|usr/local/bin)/claude'
require_archive_path 'usr/local/share/microos/extensions/github/manifest\.json'
require_archive_path 'home/microos-browser'
require_archive_path 'usr/bin/qbittorrent-nox'
require_archive_path 'root/.microos/start-torrent.sh'
echo "==> All required rootfs paths verified"
echo "==> Pre-baked ARM64 rootfs (zstd, $PARTS parts): $(du -ch "$OUT_DIR"/rootfs.part*.tar.zst | tail -n1 | cut -f1)"
cat "$OUT_DIR/rootfs.parts"
