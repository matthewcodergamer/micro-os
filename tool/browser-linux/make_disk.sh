#!/usr/bin/env bash
# Downloads Alpine's kernel and builds the software disk (needs Docker, 7z).
#   make_disk.sh OUT      -> OUT/{vmlinuz-virt,initramfs-virt,disk.sqfs,opencode-version.txt}
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
out=$(mkdir -p "$1" && cd "$1" && pwd)
iso=alpine-virt-3.19.9-x86_64.iso
url=https://dl-cdn.alpinelinux.org/alpine/v3.19/releases/x86_64
work=$(mktemp -d)
curl -fsSL --retry 4 --retry-all-errors -o "$work/$iso" "$url/$iso"
echo "$(curl -fsSL --retry 4 --retry-all-errors "$url/$iso.sha256" | cut -d' ' -f1)  $work/$iso" | sha256sum -c -
(cd "$work" && 7z x -y "$iso" boot/vmlinuz-virt boot/initramfs-virt boot/modloop-virt >/dev/null)
cp "$work/boot/vmlinuz-virt" "$work/boot/initramfs-virt" "$out/"
python3 "$here/smart_mode.py" "$work/smart"
docker run --rm -v "$here:/src:ro" -v "$work/boot:/boot-files:ro" -v "$work/smart:/smart:ro" -v "$out:/out" alpine:3.19 sh /src/rootfs.sh
