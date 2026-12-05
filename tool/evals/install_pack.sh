#!/usr/bin/env bash
# Installs Misty Smart Mode into an OpenCode config folder outside the app
# (CI, a laptop), the same files Settings > Smart Mode writes on the phone.
#   tool/evals/install_pack.sh [CONFIG_DIR]   (default ~/.config/opencode)
set -euo pipefail
here="$(cd "$(dirname "$0")/../.." && pwd)"
pack="$here/assets/opencode-pack"
dest="${1:-${XDG_CONFIG_HOME:-$HOME/.config}/opencode}"
mkdir -p "$dest"
for dir in skills agents commands tools plugins mcp evals; do
  mkdir -p "$dest/$dir"
  cp -r "$pack/$dir/." "$dest/$dir/"
done
sed "s#/root/.config/opencode#$dest#g" "$pack/smart-mode.json" > "$dest/misty-smart-mode.json"
cp "$pack/AGENTS.md" "$dest/AGENTS.md"
echo "Smart Mode installed in $dest"
