set -e
cd "$(dirname "$0")"
timeout 60 node check.mjs "$1"
