#!/usr/bin/env bash
# Imports the built Linux image into Docker as one container image.
#
#   tool/import_rootfs.sh ASSET_DIR IMAGE_NAME
#
# ASSET_DIR holds either the split parts (rootfs.parts + rootfs.partN.tar.zst)
# or an older single rootfs.tar.zst. The parts are merged into one tar stream
# on the fly (docker import reads a single archive and stops at the first
# end-of-archive marker), so nothing is unpacked to disk.
set -euo pipefail

DIR="$1"
IMAGE="$2"

if [ -s "$DIR/rootfs.parts" ]; then
  python3 - "$DIR" <<'PY' | docker import - "$IMAGE"
import subprocess, sys, tarfile

directory = sys.argv[1]
parts = [line.split()[0] for line in open(f"{directory}/rootfs.parts") if line.strip()]
with tarfile.open(fileobj=sys.stdout.buffer, mode="w|", format=tarfile.PAX_FORMAT) as out:
    for part in parts:
        zstd = subprocess.Popen(["zstd", "-dc", f"{directory}/{part}"], stdout=subprocess.PIPE)
        with tarfile.open(fileobj=zstd.stdout, mode="r|") as archive:
            for member in archive:
                data = archive.extractfile(member) if member.isfile() else None
                out.addfile(member, data)
        if zstd.wait() != 0:
            raise SystemExit(f"could not decompress {part}")
PY
  rm -f "$DIR"/rootfs.part*.tar.zst
elif [ -s "$DIR/rootfs.tar.zst" ]; then
  zstd -dc "$DIR/rootfs.tar.zst" | docker import - "$IMAGE"
  rm -f "$DIR/rootfs.tar.zst"
else
  echo "No rootfs parts or rootfs.tar.zst in $DIR" >&2
  exit 1
fi
