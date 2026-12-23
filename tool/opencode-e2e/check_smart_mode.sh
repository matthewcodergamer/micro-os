#!/usr/bin/env bash
# Runs a real OpenCode binary with Smart Mode installed against a mock model
# and checks what the model is actually sent: the skill routing, and the
# thinking level that fits the request.
#   check_smart_mode.sh /path/to/opencode
set -euo pipefail
OPENCODE="$1"
REPO="$(cd "$(dirname "$0")/../.." && pwd)"
export HOME="$(mktemp -d)"
export MOCK_LOG="$HOME/requests.jsonl" OPENCODE_DISABLE_AUTOUPDATE=1
bash "$REPO/tool/evals/install_pack.sh" >/dev/null
cat >"$HOME/.config/opencode/opencode.json" <<'J'
{"provider":{"mock":{"npm":"@ai-sdk/openai-compatible","options":{"baseURL":"http://127.0.0.1:8765/v1","apiKey":"x"},
 "models":{"mock-model":{"name":"m","reasoning":true,"tool_call":true,"variants":{"low":{"reasoningEffort":"low"},
 "high":{"reasoningEffort":"high"},"max":{"reasoningEffort":"max"}}}}}},"model":"mock/mock-model"}
J
: >"$MOCK_LOG"
python3 "$REPO/tool/opencode-e2e/mock_llm.py" >/dev/null 2>&1 &
MOCK=$!
trap 'kill $MOCK' EXIT
sleep 1
VERSION="$("$OPENCODE" --version | head -1)"
FLAGS=(--auto --format json --model mock/mock-model)
case "$VERSION" in *v2.*) FLAGS+=(--standalone) ;; esac
mkdir -p "$HOME/project" && cd "$HOME/project" && git init -q .
for prompt in "hello there" "Fix the crash in parser.js when the file is empty" \
  "A few things: 1. fix the login crash 2. add a dark mode toggle to settings 3. rename calc to total everywhere 4. write tests for the parser 5. update the README"; do
  echo "$prompt" | timeout 120 "$OPENCODE" run "${FLAGS[@]}" >/dev/null 2>&1 || echo "run failed: $prompt"
done
python3 - "$MOCK_LOG" "$VERSION" <<'PY'
import json, sys
rows = []
for line in open(sys.argv[1]):
    body = json.loads(line)
    if not body.get("tools"):
        continue  # titles
    text = " ".join(str(m.get("content")) for m in body["messages"] if m["role"] in ("system", "developer"))
    rows.append((body.get("reasoning_effort"), "Skills that fit" in text, "This is a complex request" in text))
want = [(None, False, False), ("high", True, False), ("max", True, True)]
got = [rows[i] for i in range(min(3, len(rows)))]
print(sys.argv[2], "(thinking level, skills named, complex protocol):", got)
sys.exit(0 if got == want else f"expected {want}")
PY
