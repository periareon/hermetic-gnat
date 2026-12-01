#!/usr/bin/env python3
"""Write a deterministic .tar.zst of a directory tree.

Entries are sorted, timestamps are pinned to SOURCE_DATE_EPOCH, ownership is
root:root with empty names, modes are normalised to 0755/0644, symlinks are
kept as symlinks, hard links become regular files.  The tar stream is then
compressed with the zstd CLI (Python 3.7 has no zstd module): level 19 with
a 128 MiB long-distance window, which roughly halves the archive next to
gzip because the compilers proper (cc1, cc1plus, gnat1, lto1) share most of
their code.  128 MiB is the largest window every decoder accepts without
being told about it: plain `zstd -d`, `tar`, and Bazel's zstd-jni all stop
there by default.  zstd output does not depend on the thread count but
does change between zstd versions, so package.sh passes --zstd pointing
at the one build-deps.sh built from the pinned source; with that, two
runs over identical trees give identical bytes on Linux, macOS and
Windows (msys2 Python), whenever they happen.

Usage: mktar.py [--zstd PATH] --output OUT.tar.zst --root-name NAME [--mtime EPOCH] DIR

Python 3.7 compatible (Debian 10 build container).
"""

from __future__ import annotations

import argparse
import os
import shutil
import stat
import subprocess
import sys
import tarfile

ZSTD_ARGS = ["-19", "--long=27", "-T0"]


def normalised_mode(st_mode: int) -> int:
    if stat.S_ISDIR(st_mode):
        return 0o755
    if st_mode & (stat.S_IXUSR | stat.S_IXGRP | stat.S_IXOTH):
        return 0o755
    return 0o644


def main() -> None:
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--output", required=True)
    ap.add_argument(
        "--root-name", required=True, help="name of the single top-level directory in the archive"
    )
    ap.add_argument("--mtime", type=int, default=int(os.environ.get("SOURCE_DATE_EPOCH", "0")))
    ap.add_argument("--zstd", help="zstd executable to use (default: the one on PATH)")
    ap.add_argument("directory")
    args = ap.parse_args()

    root = os.path.abspath(args.directory)
    if not os.path.isdir(root):
        sys.exit(f"not a directory: {root}")
    zstd = args.zstd or shutil.which("zstd")
    if not zstd or not os.access(zstd, os.X_OK):
        sys.exit(f"zstd not found ({zstd or 'not on PATH'}); it is needed to write {args.output}")

    entries: list[str] = []
    for dirpath, dirnames, filenames in os.walk(root):
        dirnames.sort()
        for name in sorted(dirnames + filenames):
            entries.append(os.path.join(dirpath, name))
    entries.sort()

    # The tar goes to disk first: compressing a file rather than a pipe lets
    # zstd record the content size in the frame header, and keeps the bytes
    # independent of how the stream happened to be chunked.
    plain = args.output + ".part.tar"
    tmp = args.output + ".part"
    count = 0
    with open(plain, "wb") as raw, tarfile.open(
        fileobj=raw, mode="w", format=tarfile.PAX_FORMAT
    ) as tar:
        top = tarfile.TarInfo(args.root_name)
        top.type = tarfile.DIRTYPE
        top.mode = 0o755
        top.mtime = args.mtime
        tar.addfile(top)
        for path in entries:
            rel = os.path.relpath(path, root).replace(os.sep, "/")
            st = os.lstat(path)
            info = tarfile.TarInfo(args.root_name + "/" + rel)
            info.mtime = args.mtime
            info.uid = info.gid = 0
            info.uname = info.gname = ""
            info.mode = normalised_mode(st.st_mode)
            if stat.S_ISLNK(st.st_mode):
                info.type = tarfile.SYMTYPE
                info.linkname = os.readlink(path).replace(os.sep, "/")
                tar.addfile(info)
            elif stat.S_ISDIR(st.st_mode):
                info.type = tarfile.DIRTYPE
                tar.addfile(info)
            elif stat.S_ISREG(st.st_mode):
                info.type = tarfile.REGTYPE
                info.size = st.st_size
                with open(path, "rb") as f:
                    tar.addfile(info, f)
            else:
                sys.exit(f"unsupported file type: {path}")
            count += 1
    subprocess.run([zstd, "-q", "-f", *ZSTD_ARGS, "-o", tmp, plain], check=True)
    os.remove(plain)
    os.replace(tmp, args.output)
    print(f"{args.output}: {count} entries")


if __name__ == "__main__":
    main()
