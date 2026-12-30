# shellcheck shell=bash
##
## TLS/crypto stack
##
## OpenSSL, for the https and tls protocols.
## ffmpeg does not autodetect it, so a build without --enable-openssl has no TLS.

build_openssl() {
    if build "openssl" "${VER_OPENSSL[0]}"; then
        download "https://github.com/openssl/openssl/releases/download/openssl-$CURRENT_PACKAGE_VERSION/openssl-$CURRENT_PACKAGE_VERSION.tar.gz"
        # FFmpeg 9.1 verifies TLS certificates by default, against OpenSSL's default CA file
        # and directory under OPENSSLDIR, so that has to be where macOS keeps them,
        # /etc/ssl/cert.pem. install_sw installs nothing there.
        execute ./Configure --prefix="${WORKSPACE}" --openssldir=/etc/ssl --libdir="lib" --with-zlib-include="${WORKSPACE}"/include/ --with-zlib-lib="${WORKSPACE}"/lib no-shared zlib
        execute make -j "$MJOBS"
        execute make install_sw
        build_done "openssl" "$CURRENT_PACKAGE_VERSION"
    fi
    CONFIGURE_OPTIONS+=("--enable-openssl")
}
