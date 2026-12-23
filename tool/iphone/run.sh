#!/bin/bash
# Runs tool/iphone/Tests in Mobile Safari on a simulated iPhone 11 (macOS).
#   tool/iphone/run.sh <folder of the built site> <output folder>
set -euo pipefail
site=$(cd "$1" && pwd); mkdir -p "$2"; out=$(cd "$2" && pwd); here=$(cd "$(dirname "$0")" && pwd)

root=$(mktemp -d)
ln -s "$site" "$root/micro-os"
# Notes what happens inside the page; its requests end up in server.log.
cp "$here/probe.js" "$root/probe.js"
python3 - "$site/index.html" <<'PY'
import sys
page = open(sys.argv[1]).read()
if "/probe.js" not in page:
    open(sys.argv[1], "w").write(page.replace("<body>", '<body><script src="/probe.js"></script>', 1))
PY
cat > "$root/seed.html" <<'HTML'
<meta name="viewport" content="width=device-width"><script>
localStorage.setItem("flutter.shell.experience_chosen", "true")
location.replace("/micro-os/" + location.search)
</script>
HTML
(cd "$root" && exec python3 -m http.server 8080 --bind 127.0.0.1) > "$out/server.log" 2>&1 &
server=$!
trap 'kill $server' EXIT

# The software keyboard, not the Mac's.
defaults write com.apple.iphonesimulator ConnectHardwareKeyboard -bool NO
phone=""
for runtime in $(xcrun simctl list runtimes available -j | python3 -c '
import json, sys
found = [r for r in json.load(sys.stdin)["runtimes"] if r["identifier"].split(".")[-1].startswith("iOS")]
found.sort(key=lambda r: [int(x) for x in r["version"].split(".")], reverse=True)
print("\n".join(r["identifier"] for r in found))'); do
  if phone=$(xcrun simctl create "Misty iPhone 11" "iPhone 11" "$runtime" 2>/dev/null); then echo "iPhone 11, $runtime" | tee "$out/device.txt"; break; fi
done
[ -n "$phone" ] || { echo "no runtime for an iPhone 11"; xcrun simctl list; exit 1; }
xcrun simctl boot "$phone"
xcrun simctl bootstatus "$phone" -b > /dev/null

cd "$here"
xcodegen generate --quiet
TEST_RUNNER_OUT="$out" xcodebuild test -project MistySafari.xcodeproj -scheme MistySafariTests \
  -destination "id=$phone" -derivedDataPath "$RUNNER_TEMP/derived" 2>&1 | grep -E "Test Case|error:|failed|passed|BUILD|TEST" || true
echo "== report"; cat "$out/report.txt"
python3 - "$out/server.log" > "$out/probe.txt" <<'PY'
import re, sys, urllib.parse
for line in open(sys.argv[1], errors="replace"):
    m = re.search(r'"GET /log\?(\S*) ', line)
    if m: print("\n".join(urllib.parse.unquote(m[1]).split("|")))
PY
! grep -q "after one tap false" "$out/report.txt"
