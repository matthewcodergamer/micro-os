set -e
cd "$(dirname "$0")"
timeout 30 node check.mjs "$1"
