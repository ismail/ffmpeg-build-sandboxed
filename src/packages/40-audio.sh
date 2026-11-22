# shellcheck shell=bash
##
## audio library
##

build_lame() {
    if build "lame" "${VER_LAME[0]}"; then
        download "https://sourceforge.net/projects/lame/files/lame/$CURRENT_PACKAGE_VERSION/lame-$CURRENT_PACKAGE_VERSION.tar.gz/download?use_mirror=gigenet" "lame-$CURRENT_PACKAGE_VERSION.tar.gz"
        # FFmpeg only needs libmp3lame. LAME 4.0 enables an external mpg123
        # decoder and its command-line frontend by default; neither is needed.
        execute ./configure --prefix="${WORKSPACE}" --disable-shared --enable-static --disable-decoder --disable-frontend
        execute make -j "$MJOBS"
        execute make install

        build_done "lame" "$CURRENT_PACKAGE_VERSION"
    fi
    CONFIGURE_OPTIONS+=("--enable-libmp3lame")
}

build_fdk_aac() {
    if build "fdk_aac" "${VER_FDK_AAC[0]}"; then
        download "https://sourceforge.net/projects/opencore-amr/files/fdk-aac/fdk-aac-$CURRENT_PACKAGE_VERSION.tar.gz/download?use_mirror=gigenet" "fdk-aac-$CURRENT_PACKAGE_VERSION.tar.gz"
        execute ./configure --prefix="${WORKSPACE}" --disable-shared --enable-static --enable-pic
        execute make -j "$MJOBS"
        execute make install

        build_done "fdk_aac" "$CURRENT_PACKAGE_VERSION"
    fi
    CONFIGURE_OPTIONS+=("--enable-libfdk-aac")

    # fdk-aac 3.0 builds a second library by default, libfdk-xhe-aac, the xHE-AAC (USAC)
    # encoder, and installs fdk-xhe-aac.pc next to fdk-aac.pc. FFmpeg's configure stops on
    # --enable-libfdk-xhe-aac when the library cannot be found (require_pkg_config).
    if [ -f "${WORKSPACE}/lib/pkgconfig/fdk-xhe-aac.pc" ]; then
        CONFIGURE_OPTIONS+=("--enable-libfdk-xhe-aac")
    fi
}
