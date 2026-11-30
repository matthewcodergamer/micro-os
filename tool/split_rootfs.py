#!/usr/bin/env python3
"""Split a root filesystem into N balanced, self-contained tar.zst parts.

The phone unpacks the parts at the same time (one decoder and one tar per
part), which is much faster than one long stream: writing hundreds of
thousands of small files is limited by per-file work, not by the
decompressor, so several writers keep more CPU cores and more of the flash
storage queue busy.

Each part lists its own paths with --no-recursion, so every file is in
exactly one part. Hard links are stored as regular files (--hard-dereference)
so no part depends on another. Parent directories that are split across parts
are recorded in the part that holds the directory's own files; tar creates any
missing parent on the fly, so parts may be unpacked in any order.

usage: split_rootfs.py ROOTFS_DIR OUT_DIR PARTS
writes OUT_DIR/rootfs.partN.tar.zst and OUT_DIR/rootfs.parts
("<file name> <uncompressed tar bytes>" per line).
"""
import os
import subprocess
import sys

# Per-entry cost added to the byte size, so directories full of tiny files
# (where tar spends its time creating files, not copying bytes) count as heavy.
ENTRY_COST = 16 * 1024


def scan(root):
    """Returns {rel_dir: (own [(entry, weight)], child_dirs, own_weight)} and
    the total weight of every directory subtree."""
    tree = {}
    for current, dirs, files in os.walk(root, topdown=True, followlinks=False):
        rel = os.path.relpath(current, root)
        rel = "" if rel == "." else rel
        own = []
        own_weight = ENTRY_COST
        for name in files:
            path = os.path.join(current, name)
            size = 0 if os.path.islink(path) else os.lstat(path).st_size
            entry = os.path.join(rel, name) if rel else name
            own.append((entry, size + ENTRY_COST))
            own_weight += size + ENTRY_COST
        child_dirs = []
        for name in list(dirs):
            path = os.path.join(current, name)
            entry = os.path.join(rel, name) if rel else name
            if os.path.islink(path):
                # A symlink to a directory is a leaf entry, never descended.
                own.append((entry, ENTRY_COST))
                own_weight += ENTRY_COST
                dirs.remove(name)
            else:
                child_dirs.append(entry)
        tree[rel] = (own, child_dirs, own_weight)
    totals = {}
    # Children are visited after parents by os.walk, so sum bottom-up.
    for rel in sorted(tree, key=lambda r: r.count("/") if r else -1, reverse=True):
        own, children, own_weight = tree[rel]
        totals[rel] = own_weight + sum(totals[c] for c in children)
    return tree, totals


def subtree_entries(tree, rel):
    """Every path inside directory [rel], the directory itself first."""
    out = [rel if rel else "."]
    stack = [rel]
    while stack:
        current = stack.pop()
        own, children, _ = tree[current]
        out.extend(entry for entry, _ in own)
        for child in children:
            out.append(child)
            stack.append(child)
    return out


def build_groups(tree, totals, parts):
    """Cuts the tree into groups small enough to balance across [parts].

    Light subtrees stay whole. A heavy directory is cut into its own entries
    (in chunks, so one huge flat directory can still be shared) plus its
    child directories, which are cut again if they are heavy too.
    """
    limit = totals[""] / (parts * 4)
    groups = []  # (weight, [entries])
    pending = [""]
    while pending:
        rel = pending.pop()
        own, children, own_weight = tree[rel]
        if totals[rel] <= limit:
            groups.append((totals[rel], subtree_entries(tree, rel)))
            continue
        chunk, chunk_weight = [rel if rel else "."], ENTRY_COST
        for entry, weight in own:
            if chunk and chunk_weight + weight > limit:
                groups.append((chunk_weight, chunk))
                chunk, chunk_weight = [], 0
            chunk.append(entry)
            chunk_weight += weight
        if chunk:
            groups.append((chunk_weight, chunk))
        pending.extend(children)
    return groups


def main():
    root, out_dir, parts = sys.argv[1], sys.argv[2], int(sys.argv[3])
    tree, totals = scan(root)
    groups = build_groups(tree, totals, parts)
    bins = [[] for _ in range(parts)]
    loads = [0] * parts
    for weight, entries in sorted(groups, key=lambda g: g[0], reverse=True):
        index = loads.index(min(loads))
        bins[index].append(entries)
        loads[index] += weight

    seen = set()
    manifest = []
    os.makedirs(out_dir, exist_ok=True)
    for index, groups_in_bin in enumerate(bins):
        entries = []
        for group in groups_in_bin:
            for entry in group:
                if entry not in seen:
                    seen.add(entry)
                    entries.append(entry)
        # Parents before children; "./" prefix like `tar -C root .`.
        entries.sort(key=lambda e: [] if e == "." else e.split("/"))
        listing = os.path.join(out_dir, f".rootfs.part{index}.list")
        with open(listing, "wb") as f:
            for entry in entries:
                name = "." if entry == "." else "./" + entry
                f.write(name.encode("utf-8", "surrogateescape") + b"\0")
        archive = os.path.join(out_dir, f"rootfs.part{index}.tar.zst")
        tar = subprocess.Popen(
            [
                "tar", "--hard-dereference", "--numeric-owner", "--owner=0", "--group=0",
                "-C", root, "--no-recursion", "--null", "-T", listing, "-cf", "-",
            ],
            stdout=subprocess.PIPE,
        )
        with open(archive, "wb") as out:
            zstd = subprocess.Popen(["zstd", "-T0", "-10", "-q", "-c"], stdin=tar.stdout, stdout=out)
            tar.stdout.close()
            if zstd.wait() != 0 or tar.wait() != 0:
                raise SystemExit(f"packing part {index} failed")
        expanded = subprocess.run(
            f"zstd -dc '{archive}' | wc -c", shell=True, check=True, capture_output=True, text=True
        ).stdout.strip()
        manifest.append(f"rootfs.part{index}.tar.zst {expanded}")
        os.remove(listing)
        print(f"part {index}: {len(entries)} entries, {int(expanded) / 2**30:.2f} GiB expanded, "
              f"{os.path.getsize(archive) / 2**30:.2f} GiB compressed", flush=True)

    # Every path must be in exactly one part.
    everything = set(subtree_entries(tree, ""))
    missing = everything - seen
    extra = seen - everything
    if missing:
        raise SystemExit(f"{len(missing)} paths are in no part, e.g. {sorted(missing)[:5]}")
    if extra:
        raise SystemExit(f"{len(extra)} unknown paths were listed, e.g. {sorted(extra)[:5]}")
    with open(os.path.join(out_dir, "rootfs.parts"), "w") as f:
        f.write("\n".join(manifest) + "\n")


if __name__ == "__main__":
    main()
