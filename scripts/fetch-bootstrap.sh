#!/usr/bin/env bash
# Install the pinned bootstrap GNAT (macOS and Windows only).
#
# On Linux the bootstrap compiler is the distribution GNAT inside the pinned
# build container, so this script is a no-op there.

set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck disable=SC1091
. "${here}/lib/common.sh"
pa_init

if [ "${PA_OS}" = linux ]; then
    pa_log "linux: bootstrap GNAT comes from the build container; nothing to fetch"
    command -v gnatmake >/dev/null 2>&1 || pa_die "no gnatmake in PATH; run inside the container (scripts/linux/docker-build.sh)"
    exit 0
fi

var="BOOTSTRAP_SHA256_${PA_OS}_${PA_ARCH}"
sha="${!var:-}"
[ -n "${sha}" ] || pa_die "no bootstrap archive pinned for ${PA_PLATFORM} (${var})"

name="gnat-${PA_ARCH}-${PA_OSNAME}-${BOOTSTRAP_GNAT_VERSION}"
tarball="${PA_DOWNLOADS}/${name}.tar.gz"
pa_fetch "${BOOTSTRAP_BASE_URL}/${name}.tar.gz" "${sha}" "${tarball}"

if [ -x "${PA_BOOTSTRAP}/bin/gnatmake${PA_EXE}" ]; then
    pa_log "bootstrap already installed at ${PA_BOOTSTRAP}"
else
    rm -rf "${PA_BOOTSTRAP}"
    pa_extract "${tarball}" "${PA_BOOTSTRAP}" 1
fi

# The archive's include-fixed holds copies of the SDK headers of the machine
# GNAT-FSF-builds built it on (macOS 12 for 13.2.0-2, macOS 14 for
# 14.2.0-1).  They shadow the SDK in use here, and their stdio.h no longer
# fits a macOS 15 SDK, where <_stdio.h> carries the declarations behind the
# same _STDIO_H_ guard.  Same pruning as package.sh applies to the toolchain
# we ship.
if [ "${PA_OS}" = darwin ]; then
    for fixed in "${PA_BOOTSTRAP}"/lib/gcc/*/*/include-fixed; do
        [ -d "${fixed}" ] || continue
        find "${fixed}" -mindepth 1 \
            ! -name limits.h ! -name syslimits.h ! -name README -exec rm -rf {} +
    done
fi

pa_setup_path
pa_log "bootstrap compiler: $(gcc --version | head -1)"
gnatmake --version | head -1 >&2
