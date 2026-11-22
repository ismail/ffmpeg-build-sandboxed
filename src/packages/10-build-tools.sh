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
