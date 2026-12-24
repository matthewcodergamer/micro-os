#!/bin/sh
# Builds the software disk of Misty's browser Linux: Alpine x86_64 with its
# tools and OpenCode, as one uncompressed squashfs. Runs inside a throwaway
# Alpine container (see make_disk.sh); needs /src (this folder), /smart (what
# smart_mode.py wrote), /boot-files (the ISO's modloop-virt) and /out.
#
# The page streams this disk in pieces and mounts it read-only under a RAM
# layer, so only what is in use takes memory. It is uncompressed because the
# pieces are already gzipped, and the browser unpacks those natively while
# the guest would have to emulate it.
set -eu
MIRROR=https://dl-cdn.alpinelinux.org/alpine
apk add -q --no-cache squashfs-tools curl gcc musl-dev linux-headers jq

mkdir -p /rootfs/etc/apk
cp -r /etc/apk/keys /rootfs/etc/apk/
printf '%s\n' $MIRROR/v3.19/main $MIRROR/v3.19/community > /rootfs/etc/apk/repositories
apk add -q --root /rootfs --initdb --no-cache alpine-base bash curl git nano less \
  python3 nodejs ripgrep ca-certificates libgcc libstdc++
# OpenCode's screen needs statx, which Alpine 3.19's musl does not have.
apk add -q --root /rootfs --no-cache -u -X $MIRROR/v3.22/main 'musl>=1.2.5'

# OpenCode without AVX2 (the emulated processor has none).
curl -fsSL https://registry.npmjs.org/@opencode/cli-linux-x64-baseline-musl/latest > /tmp/opencode.json
mkdir -p /tmp/opencode
curl -fsSL "$(jq -r .dist.tarball /tmp/opencode.json)" -o /tmp/opencode.tgz
echo "$(jq -r .dist.shasum /tmp/opencode.json)  /tmp/opencode.tgz" | sha1sum -c -
tar -xzf /tmp/opencode.tgz -C /tmp/opencode
install -m 755 "$(find /tmp/opencode -type f -name 'opencode*' -size +20000k | head -1)" /rootfs/usr/bin/opencode

# The kernel modules this machine uses, from the same ISO as its kernel.
unsquashfs -q -n -d /tmp/modloop /boot-files/modloop-virt
K=$(ls /tmp/modloop/modules | grep virt)
mkdir -p "/rootfs/lib/modules/$K"
cp "/tmp/modloop/modules/$K"/modules.* "/rootfs/lib/modules/$K/"
(cd "/tmp/modloop/modules/$K" && for m in fs/9p net/9p fs/netfs fs/fscache drivers/net/virtio_net \
    net/core/failover drivers/net/net_failover net/packet net/ipv6 fs/overlayfs fs/squashfs \
    drivers/block/zram mm/zsmalloc crypto/lz4 crypto/lzo lib/lz4 lib/lzo; do
  find kernel -path "kernel/$m*" -name '*.ko*'
done | sort -u | cpio -pdm "/rootfs/lib/modules/$K")

# Mixes fresh randomness into a resumed kernel and uses it at once.
mkdir -p /rootfs/usr/local/sbin
gcc -static -Os -s -o /rootfs/usr/local/sbin/misty-reseed /src/reseed.c

cp -r /src/rootfs/. /rootfs/
cp -r /smart/. /rootfs/ # OpenCode's Smart Mode (smart_mode.py)
chmod 755 /rootfs/usr/local/bin/* /rootfs/usr/local/sbin/*
cp /rootfs/root/.profile /rootfs/root/.bashrc
: > /rootfs/etc/motd
# (OpenCode itself needs /proc, so the saved machine is what tests it.)
jq -r .version /tmp/opencode.json > /out/opencode-version.txt
chroot /rootfs /usr/bin/python3 -c 'print("python works")'
chroot /rootfs /usr/bin/node -p '"node works"'
chroot /rootfs /usr/bin/git --version

mksquashfs /rootfs /out/disk.sqfs -noappend -noI -noD -noF -noX -all-root -b 131072 -no-progress -quiet \
  -wildcards -e 'tmp/*' 'root/.cache' 'root/.local' 'usr/share/man' 'var/cache/apk/*' 'etc/runlevels/*/*' \
  'usr/lib/python3*/test' 'usr/lib/python3*/ensurepip' 'usr/lib/python3*/idlelib' 'usr/lib/python3*/lib2to3'
du -sh /rootfs /out/disk.sqfs /rootfs/usr/bin/opencode
cat /out/opencode-version.txt
