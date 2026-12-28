#!/usr/bin/env python3
"""Adapt the SUSFS 5.15 fs/stat.c patch hunk for LineageOS's vfs_getattr check.

Newer 5.15.227 stable kernels (merged into lineage-24.0 on 2026-12-25) added
an error check in vfs_statx():

    error = vfs_getattr(&path, stat, request_mask, flags);
    if (error)
        goto out_path;
    stat->mnt_id = real_mount(path.mnt)->mnt_id;

SUSFS's gki-android13-5.15 patch expects stat->mnt_id immediately after
vfs_getattr(), so hunk #5 of fs/stat.c fails to apply (GNU patch cannot fuzz
over missing mid-hunk context lines). When the kernel has the error check, add
those two lines as context to that hunk and bump its old/new line counts.

Idempotent: does nothing if the check is absent or already present in the hunk.

Usage: susfs_stat_compat.py <kernel_root> <susfs-base.patch>
"""
import pathlib
import re
import sys

CHECK = re.compile(
    r"error = vfs_getattr\(&path, stat, request_mask, flags\);\s*\n"
    r"\s*if \(error\)\s*\n"
    r"\s*goto out_path;"
)
HUNK = re.compile(r"^@@ -(\d+),(\d+) \+(\d+),(\d+) @@")


def main():
    if len(sys.argv) != 3:
        raise SystemExit("usage: susfs_stat_compat.py <kernel_root> <susfs-base.patch>")
    kernel_root = pathlib.Path(sys.argv[1])
    patch_path = pathlib.Path(sys.argv[2])
    stat_c = (kernel_root / "fs/stat.c").read_text(errors="replace")
    if not CHECK.search(stat_c):
        return
    lines = patch_path.read_text().splitlines(keepends=True)
    try:
        start = lines.index("diff --git a/fs/stat.c b/fs/stat.c\n")
    except ValueError:
        raise SystemExit("susfs patch has no fs/stat.c section")
    end = next((i for i in range(start + 1, len(lines))
                if lines[i].startswith("diff --git ")), len(lines))
    section = lines[start:end]
    anchor = " \terror = vfs_getattr(&path, stat, request_mask, flags);"
    anchor_i = next((i for i, s in enumerate(section) if s.rstrip("\n") == anchor), None)
    if anchor_i is None:
        raise SystemExit("vfs_getattr anchor not found in SUSFS patch")
    hunk_i = max(i for i in range(anchor_i) if HUNK.match(section[i]))
    m = HUNK.match(section[hunk_i])
    if not any("retry:" in x for x in section[hunk_i:anchor_i]):
        raise SystemExit("vfs_statx retry label not found in SUSFS patch hunk")
    if (anchor_i + 2 < len(section)
            and section[anchor_i + 1].strip() == "if (error)"
            and section[anchor_i + 2].strip() == "goto out_path;"):
        return
    newline = "\n" if lines[0].endswith("\n") else ""
    eol = "\r\n" if "\r\n" in lines[hunk_i] else newline
    section[anchor_i + 1:anchor_i + 1] = [
        " \tif (error)" + eol,
        " \t\tgoto out_path;" + eol,
    ]
    old_start, old_count, new_start, new_count = m.groups()
    section[hunk_i] = f"@@ -{old_start},{int(old_count) + 2} +{new_start},{int(new_count) + 2} @@" \
                      + section[hunk_i][m.end():]
    lines[start:end] = section
    patch_path.write_text("".join(lines))
    print("adapted SUSFS fs/stat.c hunk for kernel vfs_getattr error check")


if __name__ == "__main__":
    main()
