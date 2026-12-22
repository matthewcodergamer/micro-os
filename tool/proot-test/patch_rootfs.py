#!/usr/bin/env python3
"""Writes the guest scripts that tool/setup.sh would create into an unpacked
rootfs, so a change to them is tested without rebuilding the image:
  patch_rootfs.py tool/setup.sh ROOTFS"""
import os, re, sys

setup, rootfs = open(sys.argv[1]).read(), sys.argv[2]
for path in ("/usr/local/bin/start-browser.sh", "/usr/local/bin/microos-app",
             "/usr/local/bin/microos-browse", "/root/.microos/start-gui.sh",
             "/etc/pulse/microos.pa"):
    match = re.search(r"cat > " + re.escape(path) + r" <<'(\w+)'\n(.*?\n)\1\n", setup, re.S)
    if not match:
        raise SystemExit(f"{path} is not written by setup.sh")
    target = rootfs + path
    with open(target, "w") as out:
        out.write(match.group(2))
    os.chmod(target, 0o644 if path.endswith(".pa") else 0o755)
    print("patched", path)
