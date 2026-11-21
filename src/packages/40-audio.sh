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

build_opus() {
    if build "opus" "${VER_OPUS[0]}"; then
        download "https://downloads.xiph.org/releases/opus/opus-$CURRENT_PACKAGE_VERSION.tar.gz"
        execute ./configure --prefix="${WORKSPACE}" --disable-shared --enable-static
        execute make -j "$MJOBS"
        execute make install

        build_done "opus" "$CURRENT_PACKAGE_VERSION"
    fi
    CONFIGURE_OPTIONS+=("--enable-libopus")
}

build_libogg() {
    if build "libogg" "${VER_LIBOGG[0]}"; then
        download "https://ftp.osuosl.org/pub/xiph/releases/ogg/libogg-$CURRENT_PACKAGE_VERSION.tar.xz"
        execute ./configure --prefix="${WORKSPACE}" --disable-shared --enable-static
        execute make -j "$MJOBS"
        execute make install
        build_done "libogg" "$CURRENT_PACKAGE_VERSION"
    fi
}

build_libvorbis() {
    if build "libvorbis" "${VER_LIBVORBIS[0]}"; then
        download "https://ftp.osuosl.org/pub/xiph/releases/vorbis/libvorbis-$CURRENT_PACKAGE_VERSION.tar.gz"
        apply_inline_patch configure.ac 's/-force_cpusubtype_ALL//g'
        execute ./autogen.sh --prefix="${WORKSPACE}"
        execute ./configure --prefix="${WORKSPACE}" --with-ogg-libraries="${WORKSPACE}"/lib --with-ogg-includes="${WORKSPACE}"/include/ --enable-static --disable-shared --disable-oggtest
        execute make -j "$MJOBS"
        execute make install

        build_done "libvorbis" "$CURRENT_PACKAGE_VERSION"
    fi
    CONFIGURE_OPTIONS+=("--enable-libvorbis")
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
    # encoder, and installs fdk-xhe-aac.pc next to fdk-aac.pc. FFmpeg 9.1 is the first
    # release with a wrapper for it, and its configure stops on --enable-libfdk-xhe-aac when
    # the library cannot be found (require_pkg_config), so the flag depends on both.
    if [ -f "${WORKSPACE}/lib/pkgconfig/fdk-xhe-aac.pc" ] && ffmpeg_at_least "9.1"; then
        CONFIGURE_OPTIONS+=("--enable-libfdk-xhe-aac")
    fi
}

build_soxr() {
    if build "soxr" "${VER_SOXR[0]}"; then
        download "https://sourceforge.net/projects/soxr/files/soxr-$CURRENT_PACKAGE_VERSION-Source.tar.xz/download?use_mirror=gigenet" "soxr-$CURRENT_PACKAGE_VERSION.tar.xz"

        mkdir build || exit
        cd build || exit
        execute cmake -DCMAKE_BUILD_TYPE=Release -DCMAKE_INSTALL_PREFIX="${WORKSPACE}" -DBUILD_SHARED_LIBS:bool=off -DWITH_OPENMP:bool=off -DBUILD_TESTS:bool=off -Wno-dev ..
        execute make -j "$MJOBS"
        execute make install

        build_done "soxr" "$CURRENT_PACKAGE_VERSION"
    fi
    CONFIGURE_OPTIONS+=("--enable-libsoxr")
}

build_libmysofa() {
    if build "libmysofa" "${VER_LIBMYSOFA[0]}"; then
        download "https://github.com/hoene/libmysofa/archive/refs/tags/v$CURRENT_PACKAGE_VERSION.tar.gz" "libmysofa-$CURRENT_PACKAGE_VERSION.tar.gz"

        # BUILD_TESTS defaults to ON and does find_package(CUnit REQUIRED), so leaving it alone
        # fails configure outright on any host without CUnit. It also guards the mysofa2json
        # tool, which is the only thing here that is not the library.
        #
        # BUILD_SHARED_LIBS and BUILD_STATIC_LIBS are separate options rather than the usual
        # single switch, and both default to ON. Only the static one is wanted; the shared
        # target additionally installs an import archive named mysofa_shared, which is dead
        # weight in a static workspace.
        #
        # CMAKE_PREFIX_PATH points FindZLIB at the static libz.a that build_zlib already
        # installed, so libmysofa does not read the SOFA files' compressed HDF5 chunks through
        # the SDK's zlib.
        execute cmake -DCMAKE_PREFIX_PATH="${WORKSPACE}" -DCMAKE_INSTALL_PREFIX="${WORKSPACE}" -DCMAKE_INSTALL_LIBDIR=lib -DCMAKE_BUILD_TYPE=Release -DBUILD_SHARED_LIBS=OFF -DBUILD_STATIC_LIBS=ON -DBUILD_TESTS=OFF -B build/
        execute cmake --build build --target install -j "$MJOBS"

        build_done "libmysofa" "$CURRENT_PACKAGE_VERSION"
    fi
    CONFIGURE_OPTIONS+=("--enable-libmysofa")
}

build_rubberband() {
    if build "rubberband" "${VER_RUBBERBAND[0]}"; then
        download "https://github.com/breakfastquay/rubberband/archive/refs/tags/v$CURRENT_PACKAGE_VERSION.tar.gz" "rubberband-$CURRENT_PACKAGE_VERSION.tar.gz"

        # src/common/mathmisc.h declares roundUp()/roundUpDiv() in terms of an unqualified
        # size_t but includes nothing that defines one. It only gets away with that by
        # accident: its sole include is sysutils.h, whose platform block picks the
        # "#elif defined(__GNUC__)" branch under clang (line 74) and so skips the stdlib.h
        # that the other branches pull in, leaving <math.h> at the bottom as the only
        # thing that ever supplied size_t transitively. Xcode 26's libc++ stopped leaking
        # it from <math.h>, so mathmisc.cpp fails with "unknown type name 'size_t'" and
        # takes the whole ninja run with it. stddef.h rather than <cstddef> because the
        # uses are unqualified and only the C header is guaranteed to declare ::size_t.
        # The replacement carries a literal backslash-newline, which is how BSD sed takes a
        # multi-line replacement.
        apply_inline_patch src/common/mathmisc.h 's|^#include "sysutils.h"|#include "sysutils.h"\
#include <stddef.h>|'

        # Rubber Band needs an FFT and a resampler, and both options default to "auto", which is
        # where a stray Homebrew package would otherwise change what gets built:
        #   -Dfft=builtin       - "auto" picks fftw if it is installed, which is GPL-only and not
        #                         built here, and otherwise vdsp, which writes a bare
        #                         "-framework Accelerate" into rubberband.pc.
        #   -Dresampler=builtin - the builtin BQResampler is what upstream's own "auto" picks
        #                         when libsamplerate and speexdsp are absent.
        # The feature options are all "auto" upstream and are turned off explicitly: ladspa and
        # lv2 would build plugins as shared libraries, vamp needs the Vamp SDK, cmdline needs
        # libsndfile, tests needs Boost, and jni needs Java. None is used by ffmpeg.
        # --default-library=static is required because upstream's default_options sets
        # default_library=both, which would install librubberband.dylib alongside the archive.
        execute meson setup build --prefix="${WORKSPACE}" --libdir="${WORKSPACE}"/lib \
            --buildtype=release --default-library=static \
            -Dfft=builtin -Dresampler=builtin \
            -Djni=disabled -Dladspa=disabled -Dlv2=disabled -Dvamp=disabled \
            -Dcmdline=disabled -Dtests=disabled
        execute ninja -C build -j "$MJOBS"
        execute ninja -C build install

        # meson never links the static library, so pkg.generate() emits a rubberband.pc whose
        # Libs is nothing but "-L${libdir} -lrubberband". The library is C++ and ffmpeg links
        # with $CC, so the C++ runtime has to be added. ffmpeg's own trailing -lstdc++
        # (configure line 7434) is the GNU runtime, not libc++.
        apply_inline_patch "${WORKSPACE}/lib/pkgconfig/rubberband.pc" "s|^\(Libs:.*\)|\1 -lc++ -lm|"

        build_done "rubberband" "$CURRENT_PACKAGE_VERSION"
    fi
    CONFIGURE_OPTIONS+=("--enable-librubberband")
}

# Audio fingerprinting, for the chromaprint muxer. Not licence-gated: ffmpeg 9.0 lists
# "chromaprint" in the plain EXTERNAL_LIBRARY_LIST (configure line 2072), not in
# EXTERNAL_LIBRARY_GPL_LIST or any of the nonfree/version3 lists, and chromaprint itself is
# LGPL-2.1-or-later. Note the ffmpeg switch is --enable-chromaprint, not --enable-libchromaprint.
build_chromaprint() {
    if build "chromaprint" "${VER_CHROMAPRINT[0]}"; then
        download "https://github.com/acoustid/chromaprint/archive/refs/tags/v$CURRENT_PACKAGE_VERSION.tar.gz" "chromaprint-$CURRENT_PACKAGE_VERSION.tar.gz"

        # FFT_LIB is pinned instead of left to autodetection, and this is the whole point of
        # the block. Chromaprint's CMakeLists offers avtx, avfft, fftw3, fftw3f, kissfft and
        # vdsp; with FFT_LIB unset it runs find_package(FFmpeg) and prefers *ffmpeg's own*
        # libavcodec/libavutil. That is circular here - chromaprint is built before ffmpeg -
        # and on a Mac with Homebrew's ffmpeg installed it would silently link this static
        # library against that one instead. fftw3 would be a new
        # package. kissfft is the only backend that needs nothing: chromaprint vendors it at
        # src/3rdparty/kissfft and cmake/modules/FindKissFFT.cmake looks nowhere else
        # (NO_DEFAULT_PATH on ${CMAKE_SOURCE_DIR}/src/3rdparty/kissfft), so it compiles
        # kiss_fft.c/kiss_fftr.c straight into libchromaprint.a.
        #
        # vdsp (Accelerate) would also need no package on macOS, but is deliberately not used:
        # nothing adds "-framework Accelerate" to libchromaprint.pc, so ffmpeg's link test
        # would fail there.
        #
        # AUDIO_PROCESSOR_LIB is pinned to a non-"swresample" value for the same
        # host-contamination reason: left empty it links libswresample if a system one is
        # found. USE_INTERNAL_AVRESAMPLE stays at its default ON, which is the bundled
        # resampler (src/avresample/resample2.c) chromaprint_start/chromaprint_feed use to
        # get to 11025 Hz - so dropping swresample costs nothing.
        #
        # BUILD_TESTS defaults to ON and pulls in the vendored googletest tree; BUILD_TOOLS
        # (fpcalc) is off by default but is named explicitly so an upstream flip cannot drag
        # in its extra dependencies.
        execute cmake -DCMAKE_INSTALL_PREFIX="${WORKSPACE}" -DCMAKE_BUILD_TYPE=Release -DBUILD_SHARED_LIBS=OFF -DBUILD_TOOLS=OFF -DBUILD_TESTS=OFF -DFFT_LIB=kissfft -DAUDIO_PROCESSOR_LIB=none -B build/
        execute cmake --build build --target install -j "$MJOBS"

        # libchromaprint.pc.cmake hardcodes "Libs: -L${libdir} -lchromaprint" and has no
        # Libs.private at all, so the archive's C++ runtime and libm references are invisible
        # to pkg-config. ffmpeg link-tests chromaprint_get_version with $CC (configure line
        # 7311) and would fail on undefined operator new / __cxa_* (the library is C++),
        # reported only as the useless "chromaprint not found".
        apply_inline_patch "${WORKSPACE}/lib/pkgconfig/libchromaprint.pc" "s|^\(Libs:.*\)|\1 -lc++ -lm|"

        build_done "chromaprint" "$CURRENT_PACKAGE_VERSION"
    fi
    CONFIGURE_OPTIONS+=("--enable-chromaprint")
}

# whisper.cpp, for the af_whisper filter (speech recognition / subtitles). Not licence-gated:
# ffmpeg 9.0 lists "whisper" in the plain EXTERNAL_LIBRARY_LIST (configure line 2162), not in
# EXTERNAL_LIBRARY_GPL_LIST or any nonfree list, and whisper.cpp is MIT. ffmpeg's check is
# pkg-config-only and link-tests a symbol:
#   enabled whisper && require_pkg_config whisper "whisper >= 1.7.5" whisper.h \
#       whisper_init_from_file_with_params                      (configure line 7465)
# so whisper.pc has to describe a *complete* link line - see the fixup below.
#
# No model is downloaded or installed. af_whisper takes model=/path/to/ggml-model.bin at
# runtime and the models range from ~75 MB to ~3 GB; shipping one would be both a licence
# question and a build this script has no business making.
build_whisper() {
    if build "whisper" "${VER_WHISPER[0]}"; then
        download "https://github.com/ggml-org/whisper.cpp/archive/refs/tags/v$CURRENT_PACKAGE_VERSION.tar.gz" "whisper-$CURRENT_PACKAGE_VERSION.tar.gz"

        # The .pc fixup below reads the installed libggml-*.a back to build the link line, so
        # archives an older version installed and this one does not must not be left there.
        execute rm -f "${WORKSPACE}"/lib/libggml*.a "${WORKSPACE}"/lib/pkgconfig/whisper.pc

        # Metal, with BLAS through Accelerate. GGML_METAL_EMBED_LIBRARY compiles
        # default.metallib into the archive instead of installing it next to the library and
        # looking it up by bundle path at runtime; a static ffmpeg binary has no bundle to find
        # it in. ggml can also load backends at runtime (GGML_BACKEND_DL), but that requires
        # BUILD_SHARED_LIBS. GGML_OPENMP is off because Apple clang has no OpenMP.
        #
        # WHISPER_BUILD_TESTS/EXAMPLES/SERVER default to ON for a standalone build and pull in
        # SDL2, a test corpus and an HTTP server; only libwhisper.a and whisper.pc are wanted.
        execute cmake -DCMAKE_PREFIX_PATH="${WORKSPACE}" -DCMAKE_INSTALL_PREFIX="${WORKSPACE}" -DCMAKE_INSTALL_LIBDIR=lib -DCMAKE_BUILD_TYPE=Release -DBUILD_SHARED_LIBS=OFF \
            -DWHISPER_BUILD_TESTS=OFF -DWHISPER_BUILD_EXAMPLES=OFF -DWHISPER_BUILD_SERVER=OFF \
            -DGGML_METAL=ON -DGGML_METAL_EMBED_LIBRARY=ON -DGGML_BLAS=ON -DGGML_OPENMP=OFF -B build/
        execute cmake --build build --target install -j "$MJOBS"

        # cmake/whisper.pc.in hardcodes "Libs: -L${libdir} -lggml  -lggml-base -lwhisper" and
        # has no Libs.private - a fixed string that mentions neither the backend archives nor
        # the C++ runtime nor the frameworks. A static build installs one archive per backend
        # (libggml-cpu.a, libggml-blas.a, libggml-metal.a), so ffmpeg's link test fails on
        # undefined ggml_backend_load_best and std::__1::* symbols and reports only the useless
        # "whisper not found". The archive list is read back from what the install produced, so
        # an archive a future release splits out is picked up. Order: libwhisper calls the ggml
        # registry, the registry calls the backends, and everything ends in ggml-base.
        WHISPER_LIBS="-lwhisper"
        if [ -f "${WORKSPACE}/lib/libggml.a" ]; then
            WHISPER_LIBS+=" -lggml"
        fi
        for WHISPER_ARCHIVE in "${WORKSPACE}"/lib/libggml-*.a; do
            case "$WHISPER_ARCHIVE" in
            # ggml-cpu and ggml-base are emitted after the loop, in that order.
            *"libggml-cpu.a" | *"libggml-base.a") continue ;;
            # No match at all: bash leaves the pattern itself in the variable.
            *"*"*) continue ;;
            esac
            WHISPER_ARCHIVE="${WHISPER_ARCHIVE##*/}"
            WHISPER_ARCHIVE="${WHISPER_ARCHIVE#lib}"
            WHISPER_LIBS+=" -l${WHISPER_ARCHIVE%.a}"
        done
        if [ -f "${WORKSPACE}/lib/libggml-cpu.a" ]; then
            WHISPER_LIBS+=" -lggml-cpu"
        fi
        if [ -f "${WORKSPACE}/lib/libggml-base.a" ]; then
            WHISPER_LIBS+=" -lggml-base"
        fi
        # ggml-metal links Foundation, Metal and MetalKit. ggml-blas uses Accelerate, and so
        # does ggml-cpu on its own (GGML_ACCELERATE, default ON, makes it call vDSP_*).
        WHISPER_LIBS+=" -lc++ -framework Foundation -framework Metal -framework MetalKit -framework Accelerate"

        # Replace the whole Libs: line rather than appending to it: the hardcoded one has the
        # archives in the wrong order, so the -lggml it already contains would still be
        # resolved before the backends were seen.
        apply_inline_patch "${WORKSPACE}/lib/pkgconfig/whisper.pc" "s|^Libs:.*|Libs: -L\${libdir} ${WHISPER_LIBS}|"

        build_done "whisper" "$CURRENT_PACKAGE_VERSION"
    fi
    CONFIGURE_OPTIONS+=("--enable-whisper")
}
