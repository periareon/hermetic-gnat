#!/usr/bin/env bash
# Verify a release archive: checksum sidecar, extraction into a fresh
# temporary directory (so nothing about the build location can help), then
# scripts/check.sh on the result.
#
#   scripts/ci/test-archive.sh path/to/gnat-<arch>-<os>-<ver>.tar.zst

set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck disable=SC1091
. "${here}/../lib/common.sh"

[ $# -eq 1 ] || pa_die "usage: $0 <archive.tar.zst>"
archive="$(cd "$(dirname "$1")" && pwd)/$(basename "$1")"
[ -f "${archive}" ] || pa_die "no such file: ${archive}"
name="$(basename "${archive}" .tar.zst)"

# The archive name carries the GCC version: check against that version's pins.
case "${name}" in
    gnat-*-*-[0-9]*.[0-9]*.[0-9]*)
        PA_GCC_VERSION="${name#gnat-*-*-}"
        export PA_GCC_VERSION
        ;;
    *) pa_die "unexpected archive name: ${name} (want gnat-<arch>-<os>-<gcc>.tar.zst)" ;;
esac
pa_log "GCC version from archive name: ${PA_GCC_VERSION}"

if [ -f "${archive}.sha256" ]; then
    expected="$(cut -d' ' -f1 "${archive}.sha256")"
    pa_verify_sha256 "${archive}" "${expected}"
    pa_log "checksum sidecar verified"
else
    pa_warn "no .sha256 sidecar next to ${archive}"
fi

# Somewhere with a short, unrelated path.  TMPDIR is honoured.
tmp="$(mktemp -d "${TMPDIR:-/tmp}/pa-check-XXXXXX")"
trap 'rm -rf "${tmp}"' EXIT
pa_log "extracting to ${tmp}"
# Piped rather than `tar --zstd`: the tar in Debian 10 and AlmaLinux 8
# predates that flag, and bsdtar on macOS only knows it with a zstd on
# PATH anyway.
command -v zstd >/dev/null 2>&1 || pa_die "zstd not found on PATH; it is needed to extract ${archive}"
zstd -dc "${archive}" | tar -xf - -C "${tmp}"
[ -d "${tmp}/${name}" ] || pa_die "archive does not contain a top-level ${name}/ directory"

# The top-level directory must be the only entry (rules_ada strips it).
entries="$(ls -A "${tmp}" | wc -l | tr -d ' ')"
[ "${entries}" = 1 ] || pa_die "archive has ${entries} top-level entries, expected exactly ${name}/"

bash "${here}/../check.sh" "${tmp}/${name}"
