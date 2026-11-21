# shellcheck shell=bash
##
## other library
##

# libcurl with HTTP/2 and HTTP/3, for the libcurl protocol that FFmpeg 9.1 added. It handles
# http:// and https:// URLs when they are prefixed with "libcurl:" or when -prefer_libcurl 1
# is set; FFmpeg's own http protocol stays the default and speaks HTTP/1.1 only. Four
# packages, built in this order:
#
#   nghttp2  HTTP/2
#   nghttp3  HTTP/3 framing and QPACK
#   ngtcp2   QUIC, with its OpenSSL crypto helper libngtcp2_crypto_ossl
#   curl     libcurl, linked against the three above, the workspace OpenSSL and zlib
#
# ngtcp2 needs the QUIC API that OpenSSL has had since 3.5 (SSL_set_quic_tls_cbs). FFmpeg
# before 9.1 has no libcurl protocol, so none of the four is built for it.
libcurl_stack_wanted() {
    ffmpeg_at_least "9.1"
}

build_nghttp2() {
    if ! libcurl_stack_wanted; then return; fi

    if build "nghttp2" "${VER_NGHTTP2[0]}"; then
        download "https://github.com/nghttp2/nghttp2/releases/download/v$CURRENT_PACKAGE_VERSION/nghttp2-$CURRENT_PACKAGE_VERSION.tar.xz"
        # --enable-lib-only builds libnghttp2 alone: no nghttp, nghttpd and nghttpx programs,
        # HPACK tools or examples, which need C++ and libraries such as libev and c-ares.
        execute ./configure --prefix="${WORKSPACE}" --disable-shared --enable-static --enable-lib-only
        execute make -j "$MJOBS"
        execute make install
        build_done "nghttp2" "$CURRENT_PACKAGE_VERSION"
    fi
}

build_nghttp3() {
    if ! libcurl_stack_wanted; then return; fi

    if build "nghttp3" "${VER_NGHTTP3[0]}"; then
        download "https://github.com/ngtcp2/nghttp3/releases/download/v$CURRENT_PACKAGE_VERSION/nghttp3-$CURRENT_PACKAGE_VERSION.tar.xz"
        execute ./configure --prefix="${WORKSPACE}" --disable-shared --enable-static --enable-lib-only
        execute make -j "$MJOBS"
        execute make install
        build_done "nghttp3" "$CURRENT_PACKAGE_VERSION"
    fi
}

build_ngtcp2() {
    if ! libcurl_stack_wanted; then return; fi

    if build "ngtcp2" "${VER_NGTCP2[0]}"; then
        download "https://github.com/ngtcp2/ngtcp2/releases/download/v$CURRENT_PACKAGE_VERSION/ngtcp2-$CURRENT_PACKAGE_VERSION.tar.xz"
        # configure decides whether to build libngtcp2_crypto_ossl with a link test against
        # `pkg-config openssl`. The workspace libcrypto.a is static and needs the libraries
        # in its Libs.private (-lz), so pkg-config runs with
        # --static; without them the test fails and configure reports "openssl does not have
        # QUIC interface". --with-openssl makes that a configure error instead of a build
        # without the crypto helper, which curl needs.
        execute ./configure PKG_CONFIG="pkg-config --static" --prefix="${WORKSPACE}" --disable-shared --enable-static --enable-lib-only --with-openssl
        execute make -j "$MJOBS"
        execute make install
        build_done "ngtcp2" "$CURRENT_PACKAGE_VERSION"
    fi
}

build_curl() {
    if ! libcurl_stack_wanted; then return; fi

    if build "curl" "${VER_CURL[0]}"; then
        # The release tag spells the version with underscores: curl-8_23_0.
        download "https://github.com/curl/curl/releases/download/curl-${CURRENT_PACKAGE_VERSION//./_}/curl-$CURRENT_PACKAGE_VERSION.tar.xz"

        # The three --with-nghttp/--with-ngtcp2 paths are required, not probed: configure
        # stops when one of them is missing, which is why --disable of any of them disables
        # curl too (see disable_dependents_of in 90-build-order.sh).
        CURL_CONFIGURE_OPTIONS=(--prefix="${WORKSPACE}" --disable-shared --enable-static
            --with-openssl="${WORKSPACE}" --with-zlib="${WORKSPACE}"
            --with-nghttp2="${WORKSPACE}" --with-ngtcp2="${WORKSPACE}" --with-nghttp3="${WORKSPACE}")
        # FFmpeg's libcurl protocol allows only http and https (CURLOPT_PROTOCOLS_STR in
        # libavformat/libcurl.c), so every other protocol is left out.
        CURL_CONFIGURE_OPTIONS+=(--disable-ftp --disable-file --disable-ipfs --disable-ldap --disable-ldaps
            --disable-rtsp --disable-dict --disable-telnet --disable-tftp --disable-pop3 --disable-imap
            --disable-smtp --disable-gopher --disable-mqtt --disable-websockets)
        # curl looks for these with pkg-config by default and would link whatever the host has,
        # which in a static build means a host library leaking in or a failed link. brotli and
        # zstd would add Content-Encoding types; gzip and deflate come from zlib. Without libpsl,
        # curl's cookie engine accepts a cookie set for a public suffix such as co.uk, which
        # only affects other sites under that suffix within the same FFmpeg run. Without
        # libidn2, host names have to be ASCII or punycode.
        CURL_CONFIGURE_OPTIONS+=(--without-brotli --without-zstd --without-libpsl --without-libidn2)
        CURL_CONFIGURE_OPTIONS+=(--disable-docs --disable-manual)
        # Verify certificates with the macOS trust store (Security framework) rather than a
        # CA bundle file, so certificates trusted in Keychain Access are trusted here too.
        # curl uses it when the application asks for the native CA store, which FFmpeg's
        # libcurl protocol always does (CURLSSLOPT_NATIVE_CA).
        CURL_CONFIGURE_OPTIONS+=(--with-apple-sectrust)
        execute ./configure "${CURL_CONFIGURE_OPTIONS[@]}"

        # The library, its headers and libcurl.pc only. The curl program is not needed, and
        # installing it would put it on PATH ahead of the system curl, where every later
        # download() would pick it up.
        execute make -C lib -j "$MJOBS"
        execute make -C lib install
        execute make -C include install
        execute make install-pkgconfigDATA
        build_done "curl" "$CURRENT_PACKAGE_VERSION"
    fi
    # libcurl is autodetected by FFmpeg's configure. --enable-libcurl makes a failed check an
    # error instead of a build without it; 95-ffmpeg.sh passes --disable-libcurl when this
    # function did not run.
    CONFIGURE_OPTIONS+=("--enable-libcurl")
}

# --with-harfbuzz=no is not optional. FreeType and harfbuzz depend on each other, and this
# script builds FreeType first, so harfbuzz is not in the workspace yet when configure runs.
# Left to autodetect, FreeType picks up a *system* harfbuzz instead: libfreetype.a then carries
# hb_shape references from its autofit module and freetype2.pc gains Requires.private: harfbuzz,
# which forms a pkg-config cycle with the workspace harfbuzz.pc built later (that one requires
# freetype2). ffmpeg's --enable-libharfbuzz link test flattens the cycle into an order where
# libfreetype.a lands after libharfbuzz.a, hb_shape stays unresolved, and configure reports the
# misleading "ERROR: harfbuzz not found using pkg-config" (issue #266).
#
# The only thing given up is harfbuzz-assisted auto-hinting inside FreeType. Text shaping for
# libass and drawtext comes from libharfbuzz itself and is unaffected.
build_freetype2() {
    if build "FreeType2" "${VER_FREETYPE2[0]}"; then
        download "https://downloads.sourceforge.net/freetype/freetype-$CURRENT_PACKAGE_VERSION.tar.xz"
        execute ./configure --prefix="${WORKSPACE}" --disable-shared --enable-static --with-harfbuzz=no
        execute make -j "$MJOBS"
        execute make install
        build_done "FreeType2" "$CURRENT_PACKAGE_VERSION"
    fi

    CONFIGURE_OPTIONS+=("--enable-libfreetype")
}
