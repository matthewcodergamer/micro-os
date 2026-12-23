set -e
cd "$(dirname "$0")"
timeout 100 python3 check.py "$1"
