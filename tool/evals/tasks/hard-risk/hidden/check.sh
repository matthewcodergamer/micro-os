set -e
cd "$(dirname "$0")"
python3 check.py "$1"
