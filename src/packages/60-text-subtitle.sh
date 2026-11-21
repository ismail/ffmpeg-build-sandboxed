# shellcheck shell=bash
##
## text shaping and subtitle library
##

build_libxml2() {
    # libxml2 is required by ffmpeg for the DASH and IMF demuxers, and is used here as
    # fontconfig's XML parser so that expat is not needed as well.
    if build "libxml2" "${VER_LIBXML2[0]}"; then
        # The series directory is derived from the pinned version.
        download "https://download.gnome.org/sources/libxml2/${CURRENT_PACKAGE_VERSION%.*}/libxml2-$CURRENT_PACKAGE_VERSION.tar.xz"
        execute ./configure --prefix="${WORKSPACE}" --disable-shared --enable-static --without-python --without-debug --without-docs
        execute make -j "$MJOBS"
        execute make install
        build_done "libxml2" "$CURRENT_PACKAGE_VERSION"
    fi
    CONFIGURE_OPTIONS+=("--enable-libxml2")
}

build_fribidi() {
    if build "fribidi" "${VER_FRIBIDI[0]}"; then
        download "https://github.com/fribidi/fribidi/releases/download/v$CURRENT_PACKAGE_VERSION/fribidi-$CURRENT_PACKAGE_VERSION.tar.xz"
        execute ./configure --prefix="${WORKSPACE}" --disable-shared --enable-static --disable-debug --disable-deprecated
        # Only the library is needed. Since 1.0.18 the bin/ man page is always rebuilt with
        # help2man, which is not installed everywhere, so bin/, doc/ and test/ are skipped.
        execute make -j "$MJOBS" SUBDIRS="gen.tab lib"
        execute make install SUBDIRS="gen.tab lib"
        build_done "fribidi" "$CURRENT_PACKAGE_VERSION"
    fi
    CONFIGURE_OPTIONS+=("--enable-libfribidi")
}

# harfbuzz dropped autotools, but it still ships a CMakeLists.txt next to its meson build, and
# cmake is built into the workspace unconditionally. That matters because harfbuzz is not
# optional: libass 0.17.5 requires it through PKG_CHECK_MODULES with no way to opt out
# (configure.ac:107), so skipping harfbuzz when meson was missing killed the whole build in
# libass configure instead of just losing complex-script shaping - see issue #268, a plain
# macOS box without Homebrew.
build_harfbuzz() {
    if build "harfbuzz" "${VER_HARFBUZZ[0]}"; then
        download "https://github.com/harfbuzz/harfbuzz/releases/download/$CURRENT_PACKAGE_VERSION/harfbuzz-$CURRENT_PACKAGE_VERSION.tar.xz"

        # download() extracts over the existing package directory, so a build/ tree left by an
        # earlier meson setup would still be there and cmake refuses to reuse it.
        execute rm -rf build

        # CoreText is off on purpose: cmake defaults HB_HAVE_CORETEXT to ON on Apple, which the
        # meson build never enabled. Nothing here shapes through it, and it only adds a
        # -framework ApplicationServices to harfbuzz.pc.
        execute cmake -DCMAKE_PREFIX_PATH="${WORKSPACE}" -DCMAKE_INSTALL_PREFIX="${WORKSPACE}" -DCMAKE_INSTALL_LIBDIR=lib \
            -DCMAKE_BUILD_TYPE=Release -DBUILD_SHARED_LIBS=OFF -DHB_HAVE_FREETYPE=ON -DHB_HAVE_CORETEXT=OFF \
            -DHB_HAVE_GLIB=OFF -DHB_HAVE_GOBJECT=OFF -DHB_HAVE_ICU=OFF -DHB_HAVE_INTROSPECTION=OFF \
            -DHB_BUILD_UTILS=OFF -B build/
        execute cmake --build build --target install -j "$MJOBS"
        build_done "harfbuzz" "$CURRENT_PACKAGE_VERSION"
    fi
    CONFIGURE_OPTIONS+=("--enable-libharfbuzz")
}

build_fontconfig() {
    # The fontconfig configuration is installed inside the workspace, so a relocated binary
    # falls back to fontconfig's built-in font directories.
    #
    # The fc-* tools are linked statically, so pkg-config has to resolve private dependencies
    # as well: freetype2.pc requires libbrotlidec, which in turn needs libbrotlicommon.
    if build "fontconfig" "${VER_FONTCONFIG[0]}"; then
        download "https://gitlab.freedesktop.org/api/v4/projects/890/packages/generic/fontconfig/$CURRENT_PACKAGE_VERSION/fontconfig-$CURRENT_PACKAGE_VERSION.tar.xz"
        execute ./configure PKG_CONFIG="pkg-config --static" --prefix="${WORKSPACE}" --disable-shared --enable-static --enable-libxml2 --disable-docs --disable-nls --disable-cache-build
        execute make -j "$MJOBS"
        execute make install
        build_done "fontconfig" "$CURRENT_PACKAGE_VERSION"
    fi
    CONFIGURE_OPTIONS+=("--enable-libfontconfig")
}

build_libunibreak() {
    # libass uses libunibreak for Unicode line breaking. Without it libass logs a warning on every
    # render and falls back to a simpler algorithm, which breaks CJK and Thai subtitles badly.
    if build "libunibreak" "${VER_LIBUNIBREAK[0]}"; then
        download "https://github.com/adah1972/libunibreak/releases/download/libunibreak_${CURRENT_PACKAGE_VERSION//./_}/libunibreak-$CURRENT_PACKAGE_VERSION.tar.gz"
        execute ./configure --prefix="${WORKSPACE}" --disable-shared --enable-static
        execute make -j "$MJOBS"
        execute make install
        build_done "libunibreak" "$CURRENT_PACKAGE_VERSION"
    fi
}

build_libass() {
    if build "libass" "${VER_LIBASS[0]}"; then
        download "https://github.com/libass/libass/releases/download/$CURRENT_PACKAGE_VERSION/libass-$CURRENT_PACKAGE_VERSION.tar.xz"
        execute ./configure --prefix="${WORKSPACE}" --disable-shared --enable-static --enable-fontconfig --enable-libunibreak --disable-test --disable-profile --disable-fuzz
        execute make -j "$MJOBS"
        execute make install
        build_done "libass" "$CURRENT_PACKAGE_VERSION"
    fi
    CONFIGURE_OPTIONS+=("--enable-libass")
}
