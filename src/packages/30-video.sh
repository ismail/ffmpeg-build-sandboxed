# shellcheck shell=bash
##
## video library
##

build_x264() {
    if build "x264" "${VER_X264[0]}"; then
        download "https://code.videolan.org/videolan/x264/-/archive/$CURRENT_PACKAGE_VERSION/x264-$CURRENT_PACKAGE_VERSION.tar.gz" "x264-$CURRENT_PACKAGE_VERSION.tar.gz"
        cd "${PACKAGES}/x264-$CURRENT_PACKAGE_VERSION" || exit
        execute ./configure --prefix="${WORKSPACE}" --enable-static --enable-pic
        execute make -j "$MJOBS"
        execute make install
        execute make install-lib-static

        build_done "x264" "$CURRENT_PACKAGE_VERSION"
    fi
    CONFIGURE_OPTIONS+=("--enable-libx264")
}

build_x265() {
    if build "x265" "${VER_X265[0]}"; then
        download "https://bitbucket.org/multicoreware/x265_git/get/$X265_COMMIT.tar.gz" "x265-$CURRENT_PACKAGE_VERSION.tar.gz"

        # Every CXXFLAGS change below is x265-local and has to be undone before the next
        # package builds, so the backup is taken here, before the first of them. Whether it
        # was set at all is kept too: autoconf adds its default -O2 only when CXXFLAGS is
        # unset, so restoring an unset CXXFLAGS as an empty one builds fdk-aac without it.
        X265_CXXFLAGS_WAS_SET="${CXXFLAGS+set}"
        X265_CXXFLAGS_BACKUP="$CXXFLAGS"
        export CXXFLAGS="-DHAVE_NEON=1 ${CXXFLAGS}"

        # x265's bundled json11 uses uint8_t without including <cstdint>, and only compiles
        # while the C++ library happens to include it from somewhere else. This has to go
        # through the environment: cmake seeds CMAKE_CXX_FLAGS from CXXFLAGS and x265 appends
        # its own -std=c++11 to it, whereas passing -DCMAKE_CXX_FLAGS on the command line
        # replaces that and the build then fails for want of C++11.
        export CXXFLAGS="-include cstdint ${CXXFLAGS}"

        # source/CMakeLists.txt selects the language standard from ENABLE_HDR10_PLUS: on for
        # gnu++11, off for gnu++98. The 8-bit pass below does not set it. Build every pass as
        # gnu++11, which the 10- and 12-bit ones already use. add_definitions() puts the flag
        # after CXXFLAGS on the command line, so it cannot be overridden from the environment.
        apply_inline_patch source/CMakeLists.txt 's/-std=gnu++98/-std=gnu++11/'

        cd build/linux || exit
        rm -rf 8bit 10bit 12bit 2>/dev/null
        mkdir -p 8bit 10bit 12bit
        cd 12bit || exit
        execute cmake ../../../source -DCMAKE_INSTALL_PREFIX="${WORKSPACE}" -DENABLE_SHARED=OFF -DBUILD_SHARED_LIBS=OFF -DHIGH_BIT_DEPTH=ON -DENABLE_HDR10_PLUS=ON -DEXPORT_C_API=OFF -DENABLE_CLI=OFF -DMAIN12=ON
        execute make -j "$MJOBS"
        cd ../10bit || exit
        execute cmake ../../../source -DCMAKE_INSTALL_PREFIX="${WORKSPACE}" -DENABLE_SHARED=OFF -DBUILD_SHARED_LIBS=OFF -DHIGH_BIT_DEPTH=ON -DENABLE_HDR10_PLUS=ON -DEXPORT_C_API=OFF -DENABLE_CLI=OFF
        execute make -j "$MJOBS"
        cd ../8bit || exit
        ln -sf ../10bit/libx265.a libx265_main10.a
        ln -sf ../12bit/libx265.a libx265_main12.a
        execute cmake ../../../source -DCMAKE_INSTALL_PREFIX="${WORKSPACE}" -DENABLE_SHARED=OFF -DBUILD_SHARED_LIBS=OFF -DEXTRA_LIB="x265_main10.a;x265_main12.a;-ldl" -DEXTRA_LINK_FLAGS=-L. -DLINKED_10BIT=ON -DLINKED_12BIT=ON
        execute make -j "$MJOBS"

        mv libx265.a libx265_main.a
        execute "${MACOS_LIBTOOL}" -static -o libx265.a libx265_main.a libx265_main10.a libx265_main12.a 2>/dev/null
        execute make install

        if [ -n "$X265_CXXFLAGS_WAS_SET" ]; then
            export CXXFLAGS="$X265_CXXFLAGS_BACKUP"
        else
            unset CXXFLAGS
        fi

        build_done "x265" "$CURRENT_PACKAGE_VERSION"
    fi
    CONFIGURE_OPTIONS+=("--enable-libx265")
}
