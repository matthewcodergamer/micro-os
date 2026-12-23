#!/usr/bin/env python3
"""Writes the guest scripts that tool/setup.sh would create into an unpacked
rootfs, so a change to them is tested without rebuilding the image:
  patch_rootfs.py tool/setup.sh ROOTFS"""
import os, re, shutil, sys

setup_path = sys.argv[1]
setup, rootfs = open(setup_path).read(), sys.argv[2]
for path in ("/usr/local/bin/start-browser.sh", "/usr/local/bin/microos-app",
             "/usr/local/bin/microos-browse", "/root/.microos/start-gui.sh",
             "/usr/local/share/misty/prompt.sh", "/etc/pulse/microos.pa"):
    match = re.search(r"cat > " + re.escape(path) + r" <<'(\w+)'\n(.*?\n)\1\n", setup, re.S)
    if not match:
        raise SystemExit(f"{path} is not written by setup.sh")
    target = rootfs + path
    os.makedirs(os.path.dirname(target), exist_ok=True)
    with open(target, "w") as out:
        out.write(match.group(2))
    os.chmod(target, 0o644 if path.endswith((".pa", "prompt.sh")) else 0o755)
    print("patched", path)

# The helpers the app adds, and the prompt line it puts in an older ~/.bashrc.
helper = os.path.join(os.path.dirname(os.path.abspath(setup_path)), "..", "assets/guest-bin/misty-agent-update")
shutil.copy(helper, rootfs + "/usr/local/bin/misty-agent-update")
os.chmod(rootfs + "/usr/local/bin/misty-agent-update", 0o755)
with open(rootfs + "/root/.bashrc", "a") as rc:
    rc.write("\n. /usr/local/share/misty/prompt.sh\n")
