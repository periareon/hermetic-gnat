#!/usr/bin/env python3
"""Print rules_ada's ``versions.bzl`` content for one hermetic-gnat release.

Reads the ``*.tar.zst.sha256`` sidecars produced by scripts/package.sh (or a
``SHA256SUMS`` file) and emits Starlark in the shape used by
``ada/private/versions.bzl`` in periareon/rules_ada: ``GNAT_VERSIONS`` keyed
by GCC version, plus the hermetic-gnat release it came from.  rules_ada's
own ``tools/update_versions`` produces the same from the GitHub release.

    tools/rules_ada_versions.py --repo periareon/hermetic-gnat --tag 2026.09.30 dist/

Asset names: gnat-<arch>-<linux|darwin|windows64>-<gcc>.tar.zst
"""

from __future__ import annotations

import argparse
import base64
import pathlib
import re
import sys

ASSET_RE = re.compile(r"^gnat-(x86_64|aarch64)-(linux|darwin|windows64)-(\d+\.\d+\.\d+)\.tar\.zst$")
PLATFORM = {
    ("x86_64", "linux"): "linux-x86_64",
    ("aarch64", "linux"): "linux-aarch64",
    ("x86_64", "darwin"): "darwin-x86_64",
    ("aarch64", "darwin"): "darwin-aarch64",
    ("x86_64", "windows64"): "windows-x86_64",
    ("aarch64", "windows64"): "windows-aarch64",
}


def integrity(hex_digest: str) -> str:
    return "sha256-" + base64.b64encode(bytes.fromhex(hex_digest)).decode()


def version_key(version: str) -> tuple[int, ...]:
    return tuple(int(p) for p in version.split("."))


def read_sums(directory: pathlib.Path) -> dict[str, str]:
    sums: dict[str, str] = {}
    sums_file = directory / "SHA256SUMS"
    files = [sums_file] if sums_file.exists() else sorted(directory.glob("*.tar.zst.sha256"))
    for f in files:
        for line in f.read_text().splitlines():
            parts = line.split()
            if len(parts) >= 2:
                sums[pathlib.Path(parts[-1]).name] = parts[0]
            elif len(parts) == 1 and f.name.endswith(".tar.zst.sha256"):
                sums[f.name[: -len(".sha256")]] = parts[0]
    return sums


def main() -> None:
    ap = argparse.ArgumentParser(
        description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter
    )
    ap.add_argument("--repo", required=True, help="GitHub owner/name hosting the releases")
    ap.add_argument("--tag", required=True, help="hermetic-gnat release tag, e.g. 2026.09.30")
    ap.add_argument("--server", default="https://github.com")
    ap.add_argument("directory", type=pathlib.Path, help="directory with the .sha256 sidecars")
    args = ap.parse_args()

    versions: dict[str, dict[str, dict[str, str]]] = {}
    for name, digest in read_sums(args.directory).items():
        m = ASSET_RE.match(name)
        if not m:
            continue
        arch, osname, gcc = m.groups()
        versions.setdefault(gcc, {})[PLATFORM[(arch, osname)]] = {
            "integrity": integrity(digest),
            "strip_prefix": name[: -len(".tar.zst")],
            "url": f"{args.server}/{args.repo}/releases/download/{args.tag}/{name}",
        }
    if not versions:
        sys.exit(f"no gnat-*.tar.zst checksums found in {args.directory}")

    out = [f'HERMETIC_GNAT_RELEASE = "{args.tag}"', "", "GNAT_VERSIONS = {"]
    for gcc in sorted(versions, key=version_key):
        out.append(f'    "{gcc}": {{')
        for platform in sorted(versions[gcc]):
            e = versions[gcc][platform]
            out.append(f'        "{platform}": {{')
            for key in ("integrity", "strip_prefix", "url"):
                out.append(f'            "{key}": "{e[key]}",')
            out.append("        },")
        out.append("    },")
    out.append("}")
    out.append("")
    out.append(f'DEFAULT_GNAT_VERSION = "{max(versions, key=version_key)}"')
    print("\n".join(out))


if __name__ == "__main__":
    main()
