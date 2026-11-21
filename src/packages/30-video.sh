# shellcheck shell=bash
##
## video library
##

build_dav1d() {
    if build "dav1d" "${VER_DAV1D[0]}"; then
        download "https://code.videolan.org/videolan/dav1d/-/archive/$CURRENT_PACKAGE_VERSION/dav1d-$CURRENT_PACKAGE_VERSION.tar.gz"
        make_dir build
        execute meson build --prefix="${WORKSPACE}" --buildtype=release --default-library=static --libdir="${WORKSPACE}"/lib
        execute ninja -C build
        execute ninja -C build install
        build_done "dav1d" "$CURRENT_PACKAGE_VERSION"
    fi
    CONFIGURE_OPTIONS+=("--enable-libdav1d")
}

build_svtav1() {
    if build "svtav1" "${VER_SVTAV1[0]}"; then
        download "https://gitlab.com/AOMediaCodec/SVT-AV1/-/archive/v$CURRENT_PACKAGE_VERSION/SVT-AV1-v$CURRENT_PACKAGE_VERSION.tar.gz" "svtav1-$CURRENT_PACKAGE_VERSION.tar.gz"
        cd "${PACKAGES}/svtav1-$CURRENT_PACKAGE_VERSION/Build/linux" || exit
        execute cmake -DCMAKE_INSTALL_PREFIX="${WORKSPACE}" -DENABLE_SHARED=off -DBUILD_SHARED_LIBS=OFF ../.. -G"Unix Makefiles" -DCMAKE_BUILD_TYPE=Release
        execute make -j "$MJOBS"
        execute make install
        execute cp SvtAv1Enc.pc "${WORKSPACE}/lib/pkgconfig/"
        build_done "svtav1" "$CURRENT_PACKAGE_VERSION"
    fi
    CONFIGURE_OPTIONS+=("--enable-libsvtav1")
}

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
        # package builds, so the backup is taken here, before the first of them.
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

        export CXXFLAGS="$X265_CXXFLAGS_BACKUP"

        build_done "x265" "$CURRENT_PACKAGE_VERSION"
    fi
    CONFIGURE_OPTIONS+=("--enable-libx265")
}

build_libvpx() {
    if build "libvpx" "${VER_LIBVPX[0]}"; then
        download "https://github.com/webmproject/libvpx/archive/refs/tags/v$CURRENT_PACKAGE_VERSION.tar.gz" "libvpx-$CURRENT_PACKAGE_VERSION.tar.gz"

        apply_inline_patch build/make/Makefile "s/,--version-script//g"
        apply_inline_patch build/make/Makefile "s/-Wl,--no-undefined -Wl,-soname/-Wl,-undefined,error -Wl,-install_name/g"

        execute ./configure --prefix="${WORKSPACE}" --disable-unit-tests --disable-shared --disable-examples --enable-vp9-highbitdepth
        execute make -j "$MJOBS"
        execute make install

        build_done "libvpx" "$CURRENT_PACKAGE_VERSION"
    fi
    CONFIGURE_OPTIONS+=("--enable-libvpx")
}

build_vid_stab() {
    if build "vid_stab" "${VER_VID_STAB[0]}"; then
        download "https://github.com/georgmartius/vid.stab/archive/v$CURRENT_PACKAGE_VERSION.tar.gz" "vid.stab-$CURRENT_PACKAGE_VERSION.tar.gz"
        execute cmake -DBUILD_SHARED_LIBS=OFF -DCMAKE_INSTALL_PREFIX="${WORKSPACE}" -DUSE_OMP=OFF -DENABLE_SHARED=off .
        execute make -j "$MJOBS"
        execute make install

        build_done "vid_stab" "$CURRENT_PACKAGE_VERSION"
    fi
    CONFIGURE_OPTIONS+=("--enable-libvidstab")
}

build_zimg() {
    if build "zimg" "${VER_ZIMG[0]}"; then
        download "https://github.com/sekrit-twc/zimg/archive/refs/tags/release-$CURRENT_PACKAGE_VERSION.tar.gz" "zimg-$CURRENT_PACKAGE_VERSION.tar.gz" "zimg"
        cd "zimg-release-$CURRENT_PACKAGE_VERSION" || exit
        execute glibtoolize -i -f -q
        execute ./autogen.sh --prefix="${WORKSPACE}"
        execute ./configure --prefix="${WORKSPACE}" --enable-static --disable-shared
        execute make -j "$MJOBS"
        execute make install
        build_done "zimg" "$CURRENT_PACKAGE_VERSION"
    fi
    CONFIGURE_OPTIONS+=("--enable-libzimg")
}

# libvmaf is a quality metric, not a codec: it backs the vmaf filter, which scores a
# distorted stream against a reference.
build_libvmaf() {
    if build "libvmaf" "${VER_LIBVMAF[0]}"; then
        download "https://github.com/Netflix/vmaf/archive/refs/tags/v$CURRENT_PACKAGE_VERSION.tar.gz" "vmaf-$CURRENT_PACKAGE_VERSION.tar.gz"

        # The default VMAF models ship as JSON under model/ and are compiled into the library
        # with xxd, which macOS has in /usr/bin. vf_libvmaf's "model" option defaults to
        # vmaf_v0.6.1 and loads it from there, so without them the filter fails at runtime.

        # The meson project lives in libvmaf/, not at the top of the repository.
        cd libvmaf || exit

        # enable_float pulls in the legacy floating-point feature extractors, which only add the
        # vmaf_float_* model variants ffmpeg never asks for by default; the fixed-point path is the
        # one upstream recommends. enable_tools would build the "vmaf" CLI and enable_docs wants
        # doxygen - neither is of any use to ffmpeg.
        execute meson setup build --prefix="${WORKSPACE}" --libdir="${WORKSPACE}"/lib --buildtype=release --default-library=static \
            -Denable_tests=false -Denable_docs=false -Denable_tools=false \
            -Denable_float=false -Dbuilt_in_models=true
        execute ninja -C build -j "$MJOBS"
        execute ninja -C build install

        # libvmaf bundles libsvm (src/libsvm/svm.cpp) and compiles it into libvmaf.a, so the archive
        # needs the C++ runtime. meson never links the static library, so it does not notice and
        # generates a libvmaf.pc without it; ffmpeg links with $CC, and its configure would report
        # only the misleading "libvmaf not found using pkg-config".
        apply_inline_patch "${WORKSPACE}/lib/pkgconfig/libvmaf.pc" "s|^\(Libs:.*\)|\1 -lc++|"

        build_done "libvmaf" "$CURRENT_PACKAGE_VERSION"
    fi
    CONFIGURE_OPTIONS+=("--enable-libvmaf")
}
