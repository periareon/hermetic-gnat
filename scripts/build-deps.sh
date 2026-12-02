#!/usr/bin/env bash
# Build GMP, MPFR, MPC and (except on macOS) ISL as static, PIC libraries
# into $PA_DEPS.  They are linked into the compiler proper, so the shipped
# toolchain has no runtime dependency on them.  Also builds the pinned zstd
# that package.sh compresses the archive with.

set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck disable=SC1091
. "${here}/lib/common.sh"
pa_init
pa_setup_path
triple="$(pa_triple)"

# The archive compressor.  Built from the pinned source so that the same
# tree gives the same bytes on every build host and at any later date (the
# zstd on PATH moves with brew/pacman).  Without zlib/lzma/lz4 support so
# that no system library is picked up; threading stays on, zstd output
# does not depend on the thread count.
build_zstd() {
    local out="${PA_DEPS}/bin/zstd${PA_EXE}"
    if [ -x "${out}" ]; then
        pa_log "zstd already built: ${out}"
        return 0
    fi
    local src="${PA_SRC}/zstd-${ZSTD_VERSION}" bld="${PA_BUILD}/zstd-${ZSTD_VERSION}"
    [ -d "${src}" ] || pa_die "zstd source not unpacked at ${src}; run fetch-sources.sh first"
    pa_log "building zstd ${ZSTD_VERSION}"
    rm -rf "${bld}"; cp -a "${src}" "${bld}"
    local make_args=(-C "${bld}/programs" -j"${PA_JOBS}" CC="${CC:-gcc}"
                     HAVE_ZLIB=0 HAVE_LZMA=0 HAVE_LZ4=0)
    case "${PA_OS}" in
        # On Windows zstd threads with the Win32 API, but its Makefile still
        # links -pthread, and the bootstrap GNAT (win32 thread model) has no
        # libpthread to satisfy that.
        windows) pa_run make "${make_args[@]}" THREAD_LD= zstd ;;
        *)       pa_run make "${make_args[@]}" zstd ;;
    esac
    mkdir -p "${PA_DEPS}/bin"
    install -m 0755 "${bld}/programs/zstd${PA_EXE}" "${out}"
    rm -rf "${bld}"
    "${out}" --version >&2
}
build_zstd

if [ -f "${PA_DEPS}/.done" ]; then
    pa_log "deps already built in ${PA_DEPS}"
    exit 0
fi

# Common configure options.  --with-pic matters: stage 2/3 of the GCC
# bootstrap are compiled by a compiler that defaults to PIE on Linux, and
# non-PIC static archives cannot be linked into PIE executables.
common=(
    "--prefix=${PA_DEPS}"
    "--build=${triple}" "--host=${triple}"
    --disable-shared --enable-static --with-pic
    --disable-dependency-tracking
)

build_one() {
    local name="$1"; shift
    local src="${PA_SRC}/${name}"
    local bld="${PA_BUILD}/${name}"
    pa_log "building ${name}"
    rm -rf "${bld}"; mkdir -p "${bld}"
    (
        cd "${bld}"
        pa_run "${src}/configure" "${common[@]}" "$@"
        pa_run make -j"${PA_JOBS}"
        pa_run make install
    )
    rm -rf "${bld}"
}

# gmp: -std=gnu17 keeps 6.3.0 building with GCC >= 15 (C23 default).
build_one "gmp-${GMP_VERSION}" CFLAGS="-O2 -std=gnu17"
build_one "mpfr-${MPFR_VERSION}" "--with-gmp=${PA_DEPS}"
build_one "mpc-${MPC_VERSION}"  "--with-gmp=${PA_DEPS}" "--with-mpfr=${PA_DEPS}"
if [ "${PA_OS}" != darwin ]; then
    build_one "isl-${ISL_VERSION}" "--with-gmp-prefix=${PA_DEPS}"
fi

# No libtool archives: they embed absolute build paths and confuse later links.
find "${PA_DEPS}" -name '*.la' -delete
touch "${PA_DEPS}/.done"
