# shellcheck shell=bash
##
## compression
##

build_zlib() {
    if build "zlib" "${VER_ZLIB[0]}"; then
        download "https://github.com/madler/zlib/releases/download/v$CURRENT_PACKAGE_VERSION/zlib-$CURRENT_PACKAGE_VERSION.tar.gz"
        execute ./configure --static --prefix="${WORKSPACE}"
        execute make -j "$MJOBS"
        execute make install
        build_done "zlib" "$CURRENT_PACKAGE_VERSION"
    fi
}

# liblzma, for LZMA-compressed TIFF decoding. ffmpeg autodetects lzma, and the macOS SDK
# has no lzma.h, so without this it would be left out without a message. Only the library
# is wanted, so every tool and script the package would otherwise install is switched off.
build_xz() {
    if build "xz" "${VER_XZ[0]}"; then
        download "https://github.com/tukaani-project/xz/releases/download/v$CURRENT_PACKAGE_VERSION/xz-$CURRENT_PACKAGE_VERSION.tar.gz"
        execute ./configure --prefix="${WORKSPACE}" --disable-shared --enable-static \
            --disable-dependency-tracking --disable-doc --disable-nls --disable-scripts \
            --disable-xz --disable-xzdec --disable-lzmadec --disable-lzmainfo --disable-lzma-links
        execute make -j "$MJOBS"
        execute make install
        build_done "xz" "$CURRENT_PACKAGE_VERSION"
    fi
    # Passed explicitly rather than left to autodetection. configure line 8361 turns an
    # explicit request that cannot be satisfied into a hard error ("lzma requested but not
    # found"), which is the whole point: if the liblzma built above ever fails to be picked
    # up, the build says so instead of quietly producing a binary without it.
    CONFIGURE_OPTIONS+=("--enable-lzma")
}

# libbz2, for bzlib-compressed Matroska tracks, built statically rather than linking the
# SDK's.
#
# No configure script - bzip2 is a hand-written Makefile - and no pkg-config file either,
# which is fine because ffmpeg probes it with check_lib rather than pkg-config (line 7272).
# Only the archive and its header are installed: "make install" would additionally put four
# executables and their man pages into the workspace, and the default "all" target builds
# those plus runs the compression self-test. CC is passed explicitly because the Makefile
# hardcodes CC=gcc, which is not a safe assumption on macOS; CFLAGS is deliberately left
# alone, since overriding it on the command line would drop the Makefile's own $(BIGFILES)
# and with it -D_FILE_OFFSET_BITS=64.
build_bzip2() {
    if build "bzip2" "${VER_BZIP2[0]}"; then
        download "https://sourceware.org/pub/bzip2/bzip2-$CURRENT_PACKAGE_VERSION.tar.gz"
        execute make -j "$MJOBS" libbz2.a CC="${CC:-cc}"
        # mkdir -p, not make_dir: make_dir removes the directory first, and by this point
        # zlib has already installed into both of these.
        execute mkdir -p "${WORKSPACE}/lib" "${WORKSPACE}/include"
        execute cp -f libbz2.a "${WORKSPACE}/lib/libbz2.a"
        execute cp -f bzlib.h "${WORKSPACE}/include/bzlib.h"
        build_done "bzip2" "$CURRENT_PACKAGE_VERSION"
    fi
    # Explicit for the same reason as --enable-lzma above: configure line 8361 makes an
    # unsatisfiable explicit request fatal, so a regression here is loud rather than silent.
    CONFIGURE_OPTIONS+=("--enable-bzlib")
}
