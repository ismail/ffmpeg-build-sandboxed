# shellcheck shell=bash
##
## other library
##

build_libsdl() {
    # Keep this on SDL 2.x. ffplay is the only thing that links SDL, and ffmpeg 9.0 accepts
    # SDL2 only: ffplay_deps lists sdl2, and configure tests for "sdl2 >= 2.0.1 sdl2 < 3.0.0",
    # so an SDL3 build is ignored and no sdl2.pc is produced. ffplay is then silently skipped,
    # because configure just drops it from the program list instead of failing. The build still
    # reports success, but the docker images fail later when they copy the missing binary, and
    # a build host that happens to have its own SDL2 installed hides the problem entirely.
    if build "libsdl" "${VER_LIBSDL[0]}" "$MACOS_INTEL_BUILD_VARIANT"; then
        download "https://github.com/libsdl-org/SDL/releases/download/release-$CURRENT_PACKAGE_VERSION/SDL2-$CURRENT_PACKAGE_VERSION.tar.gz"
        SDL_CONFIGURE_OPTIONS=(--prefix="${WORKSPACE}" --disable-shared --enable-static)
        if $MACOS_INTEL; then
            SDL_CONFIGURE_OPTIONS+=(--disable-video-x11)
        fi
        execute ./configure "${SDL_CONFIGURE_OPTIONS[@]}"
        execute make -j "$MJOBS"
        execute make install

        build_done "libsdl" "$CURRENT_PACKAGE_VERSION" "$MACOS_INTEL_BUILD_VARIANT"
    fi
}

# Snappy is what the HAP encoder is built on: configure.3221 has hap_encoder_deps="libsnappy",
# so without this there is no hap/hap_alpha/hap_q encoder at all (decoding is unaffected).
# Not licence-gated: ffmpeg 9.0 lists libsnappy in the plain EXTERNAL_LIBRARY_LIST, not in
# EXTERNAL_LIBRARY_GPL_LIST, and snappy itself is BSD-3-Clause.
build_libsnappy() {
    if build "libsnappy" "${VER_LIBSNAPPY[0]}"; then
        # The tag archive is named after the bare tag ("1.3.1.tar.gz"), so the filename has to
        # be given explicitly or download() would derive a directory named after the bare version.
        download "https://github.com/google/snappy/archive/refs/tags/$CURRENT_PACKAGE_VERSION.tar.gz" "snappy-$CURRENT_PACKAGE_VERSION.tar.gz"

        # SNAPPY_BUILD_TESTS and SNAPPY_BUILD_BENCHMARKS both default to ON and both pull in
        # third_party/googletest and third_party/benchmark, which are git submodules: the
        # release tarball contains only the empty third_party directories, so leaving either
        # on turns into a cmake configure error. SNAPPY_INSTALL defaults to ON and is spelled
        # out because it is the one option that must not drift - it is what installs
        # libsnappy.a and snappy-c.h, the two things ffmpeg's check needs.
        # BUILD_SHARED_LIBS already defaults to OFF here (snappy redeclares it), set anyway
        # so the static-only requirement does not depend on an upstream default.
        execute cmake -DCMAKE_INSTALL_PREFIX="${WORKSPACE}" -DCMAKE_INSTALL_LIBDIR=lib \
            -DCMAKE_BUILD_TYPE=Release -DBUILD_SHARED_LIBS=OFF \
            -DSNAPPY_BUILD_TESTS=OFF -DSNAPPY_BUILD_BENCHMARKS=OFF \
            -DSNAPPY_FUZZING_BUILD=OFF -DSNAPPY_INSTALL=ON \
            -B build/
        execute cmake --build build --target install -j "$MJOBS"

        # No .pc to patch, deliberately: snappy's install() rules cover the archive, four
        # headers and a cmake package config, and nothing else. That is fine here because
        # ffmpeg's check is `require libsnappy snappy-c.h snappy_compress -lsnappy -lstdc++`
        # (check_lib, not require_pkg_config), which supplies the C++ runtime itself - so the
        # .pc-Libs fixup used by build_libvpl and build_libplacebo has nothing to attach to
        # and is not needed. ffmpeg's hardcoded -lstdc++ is also correct on macOS: Apple's
        # toolchain resolves -lstdc++ onto libc++, verified by linking a C++ archive from a C
        # main with -lstdc++ (the result records /usr/lib/libc++.1.dylib).
        build_done "libsnappy" "$CURRENT_PACKAGE_VERSION"
    fi
    CONFIGURE_OPTIONS+=("--enable-libsnappy")
}

# libssh provides the sftp:// protocol. The guard below is a dependency guard - see the
# comment on it.
#
# ffmpeg's check is pkg-config-only with no fallback:
#   require_pkg_config libssh "libssh >= 0.6.0" libssh/sftp.h sftp_init
# so a working libssh.pc is as much a deliverable here as libssh.a is.
build_libssh() {
    # libssh needs a crypto backend and the only one this script can offer is the OpenSSL it
    # builds into the workspace - and build_openssl returns early unless OpenSSL is the TLS
    # backend. Test for the artefact, and test the file rather than library_exists
    # "libcrypto": PKG_CONFIG_PATH also contains the system directories, so a
    # distro libcrypto.pc would be a false positive and cmake would then link libssh against
    # a shared system OpenSSL, which a static build cannot use.
    #
    # --fetch-only has built nothing, so there it asks whether openssl will be built, which
    # build_openssl does exactly when it is the TLS backend.
    if $FETCH_ONLY; then
        if [ "$TLS_BACKEND" != "openssl" ]; then return; fi
    elif [ ! -f "${WORKSPACE}/lib/libcrypto.a" ]; then
        echo "Skipping libssh: no static OpenSSL in the workspace, and libssh needs a crypto backend."
        return
    fi

    if build "libssh" "${VER_LIBSSH[0]}"; then
        # Upstream files the tarballs under a major.minor series directory, so that part of
        # the path is derived from the pinned version - same idiom as build_gnutls.
        download "https://www.libssh.org/files/${CURRENT_PACKAGE_VERSION%.*}/libssh-$CURRENT_PACKAGE_VERSION.tar.xz"

        # BUILD_SHARED_LIBS=OFF is the *only* correct way to get a static libssh here, and
        # the option that looks right is a trap. libssh's src/CMakeLists.txt defines a second
        # target "ssh-static" behind BUILD_STATIC_LIB, but that block (0.12.2, lines 447-490)
        # carries no install() rule at all - the archive is left in the build tree. The single
        # install(TARGETS ssh ... ARCHIVE DESTINATION ...) belongs to the "ssh" target, which
        # is what BUILD_SHARED_LIBS=OFF turns into a static library. BUILD_STATIC_LIB is also
        # force-enabled by any of the *_TESTING options, so it exists purely to give the test
        # suite something to link against.
        #
        # OPENSSL_ROOT_DIR + OPENSSL_USE_STATIC_LIBS pin FindOpenSSL to the workspace build
        # (find_package(OpenSSL 1.1.1 REQUIRED) in CMakeLists.txt would otherwise happily take
        # a system libssl.so). WITH_GCRYPT/WITH_MBEDTLS are OFF by default, but are spelled out
        # because they are what selects the backend: libssh's CMakeLists.txt only falls through
        # to find_package(OpenSSL) when both are off.
        #
        # Everything else is dead weight for an sftp:// client and is switched off explicitly
        # because all of these default to ON: SERVER (the SSH server half), ZLIB (compression
        # is negotiated off by default and libssh does not put -lz into its .pc, so keeping it
        # would only add an undeclared link dependency), GSSAPI (would opportunistically link
        # the host's krb5), PCAP (packet-capture debug output), NACL (a second curve25519
        # implementation), EXAMPLES, and SYMBOL_VERSIONING (a --version-script linker flag that
        # means nothing for an archive). SFTP is what ffmpeg uses and stays on.
        execute cmake -DCMAKE_INSTALL_PREFIX="${WORKSPACE}" -DCMAKE_INSTALL_LIBDIR=lib \
            -DCMAKE_BUILD_TYPE=Release -DBUILD_SHARED_LIBS=OFF \
            -DOPENSSL_ROOT_DIR="${WORKSPACE}" -DOPENSSL_USE_STATIC_LIBS=TRUE \
            -DWITH_GCRYPT=OFF -DWITH_MBEDTLS=OFF \
            -DWITH_SFTP=ON -DWITH_SERVER=OFF -DWITH_ZLIB=OFF -DWITH_GSSAPI=OFF \
            -DWITH_PCAP=OFF -DWITH_NACL=OFF -DWITH_EXAMPLES=OFF -DWITH_SYMBOL_VERSIONING=OFF \
            -DUNIT_TESTING=OFF -DCLIENT_TESTING=OFF -DSERVER_TESTING=OFF \
            -B build/
        execute cmake --build build --target install -j "$MJOBS"

        # libssh.pc.cmake hardcodes "Libs: -L${libdir} -lssh" and only ever fills
        # Requires.private from GSSAPI, so the crypto backend is never declared. That is
        # invisible for a shared libssh (libssh.so records its own NEEDED entries) and fatal
        # for this one: ffmpeg runs pkg-config with --static and link-tests sftp_init, which
        # dies on a wall of undefined BN_new/BN_bin2bn/EVP_* from libcrypto. Requires.private
        # rather than a literal -lcrypto so that OpenSSL's own private libs (-ldl -pthread)
        # come along too - libcrypto.pc is in the same workspace, installed by build_openssl.
        apply_inline_patch "${WORKSPACE}/lib/pkgconfig/libssh.pc" "s|^Requires.private:.*|Requires.private: libcrypto|"

        build_done "libssh" "$CURRENT_PACKAGE_VERSION"
    fi
    CONFIGURE_OPTIONS+=("--enable-libssh")
}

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
# ngtcp2 needs the QUIC API that OpenSSL has had since 3.5 (SSL_set_quic_tls_cbs). ngtcp2 and
# curl could use GnuTLS instead, but that combination is not built here, so --tls=gnutls
# builds no libcurl. FFmpeg before 9.1 has no libcurl protocol, so none of the four is built
# for it either.
libcurl_stack_wanted() {
    ffmpeg_at_least "9.1" && [ "$TLS_BACKEND" = "openssl" ]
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
        # in its Libs.private (-lz, and -ldl -pthread on Linux), so pkg-config runs with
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
        if [[ "$OSTYPE" == "darwin"* ]]; then
            # Verify certificates with the macOS trust store (Security framework) rather than a
            # CA bundle file, so certificates trusted in Keychain Access are trusted here too.
            # curl uses it when the application asks for the native CA store, which FFmpeg's
            # libcurl protocol always does (CURLSSLOPT_NATIVE_CA). On Linux configure picks the
            # distribution's CA bundle and directory, /etc/ssl/certs/ca-certificates.crt and
            # /etc/ssl/certs on Debian and Ubuntu.
            CURL_CONFIGURE_OPTIONS+=(--with-apple-sectrust)
        fi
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
