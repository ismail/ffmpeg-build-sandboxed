# shellcheck shell=bash
##
## FFmpeg
##

# No --extra-version, and nothing done about a .git directory around the build: a release
# tarball carries its version in a file (FF_VERSION), which ffbuild/version.sh prefers to
# anything git says, so "ffmpeg -version" shows the release number as it is.

# Unlike every dependency above, ffmpeg deliberately takes part in none of the
# .done bookkeeping: no build() guard, no build_done(). CONFIGURE_OPTIONS is
# assembled from the command-line flags and from which dependencies actually got
# built, so a cached ffmpeg from a previous run would not correspond to the
# options requested this time. It is rebuilt unconditionally, and the banner
# below is a plain echo rather than build() so the "already built, remove the
# lockfile" message can never appear for it.
echo ""
if $FETCH_ONLY; then
    echo "fetching ffmpeg - version $FFMPEG_VERSION"
else
    echo "building ffmpeg - version $FFMPEG_VERSION"
fi
echo "======================="
# ffmpeg is downloaded outside of build(), so tell download() which SHA_ entry to
# use for the integrity check.
# shellcheck disable=SC2034 # read by download() in 30-helpers.sh
CURRENT_PACKAGE_NAME="ffmpeg"
# Otherwise report_failure() shows the version of the last package built before ffmpeg.
# shellcheck disable=SC2034 # read by report_failure() in 30-helpers.sh
CURRENT_PACKAGE_VERSION="$FFMPEG_VERSION"
$FETCH_ONLY || start_package_log ffmpeg "$FFMPEG_VERSION"
# ffmpeg_tarball_url in 30-helpers.sh builds the actual download URL from
# FFMPEG_VERSION; the local filename here just needs to carry the version too,
# so a cached tarball from a previous run is never mistaken for this one.
FFMPEG_ARCHIVE="FFmpeg-release-$FFMPEG_VERSION.tar.gz"

# The tarball has no checksum of its own (see VER_FFMPEG in 10-versions.sh), so
# --fetch-only records the SHA-256 of what it downloaded, and any later run that finds
# the record checks the cached tarball against it. --offline therefore builds exactly
# the bytes --fetch-only fetched, and whose signature sandbox-build checked.
FFMPEG_SHA_FILE="$PACKAGES/$FFMPEG_ARCHIVE.sha256"
if [ -s "$FFMPEG_SHA_FILE" ]; then
    # Anything else is not repeated in a message: it could be a link to another file.
    if [ -L "$FFMPEG_SHA_FILE" ] || ! grep -qxE '[0-9a-f]{64}' "$FFMPEG_SHA_FILE"; then
        echo "Error: $FFMPEG_SHA_FILE is not a SHA-256 that --fetch-only recorded. Delete it, and fetch again." >&2
        exit 1
    fi
    # shellcheck disable=SC2034 # read indirectly by download(), see 10-versions.sh
    VER_FFMPEG[1]=$(cat "$FFMPEG_SHA_FILE")
elif $OFFLINE && [ -s "$PACKAGES/$FFMPEG_ARCHIVE" ]; then
    echo "Warning: no checksum was recorded for $FFMPEG_ARCHIVE, so it is used unverified."
fi

if $FETCH_ONLY; then
    # In a subshell like every package: under --fetch-only, download() ends with exit.
    (download "$(ffmpeg_tarball_url "$FFMPEG_VERSION")" "$FFMPEG_ARCHIVE") || exit 1
    if [ ! -s "$FFMPEG_SHA_FILE" ]; then
        if ! sha256_of "$PACKAGES/$FFMPEG_ARCHIVE" >"$FFMPEG_SHA_FILE.part" ||
            ! mv -f "$FFMPEG_SHA_FILE.part" "$FFMPEG_SHA_FILE"; then
            rm -f "$FFMPEG_SHA_FILE.part"
            exit 1
        fi
    fi

    # The release tarball's signature. Fetched but not checked here:
    # sandbox-build checks it between the phases with gpg and the user's keyring, and
    # stops unless it is a good signature from FFmpeg's release key. One attempt rather
    # than download_with_retries, because a missing signature is an answer, not a hiccup.
    FFMPEG_SIGNATURE="$PACKAGES/$FFMPEG_ARCHIVE.asc"
    if [ ! -s "$FFMPEG_SIGNATURE" ]; then
        if ! curl -L "${DOWNLOAD_CURL_OPTIONS[@]}" -o "$FFMPEG_SIGNATURE.part" "$(ffmpeg_tarball_url "$FFMPEG_VERSION").asc" ||
            ! mv -f "$FFMPEG_SIGNATURE.part" "$FFMPEG_SIGNATURE"; then
            rm -f "$FFMPEG_SIGNATURE.part"
            echo "Note: ffmpeg.org has no PGP signature for this tarball."
        fi
    fi

    {
        echo "ffmpeg_version=$FFMPEG_VERSION"
        echo "ffmpeg_archive=$FFMPEG_ARCHIVE"
        echo "args=$(fetch_state_args)"
    } >"$FETCH_STATE_FILE"

    echo ""
    echo "Fetching done. Every source this build needs is in $PACKAGES."
    # sandbox-build has yet to check the signature, and builds in its sandbox.
    if [ -z "$SANDBOX_BUILD" ]; then
        echo "Build without network access, with the same options:"
        echo "  $PROGNAME --build --offline $(fetch_state_args)"
    fi
    exit 0
fi

download "$(ffmpeg_tarball_url "$FFMPEG_VERSION")" "$FFMPEG_ARCHIVE"

# Nothing is autodetected, so that every Mac builds the same FFmpeg whatever is installed on it.
# These are the parts of macOS it uses, and the zlib built here. Left out on purpose: bzlib,
# only for bzip2-compressed Matroska tracks, and lzma, only for LZMA-compressed TIFF.
CONFIGURE_OPTIONS+=("--disable-autodetect" "--enable-appkit" "--enable-audiotoolbox"
    "--enable-avfoundation" "--enable-coreimage" "--enable-iconv" "--enable-zlib")
# Apple's Metal compiler comes with Xcode, not with the command line tools, and since Xcode 26
# as a separate download.
if xcrun -sdk macosx metal -v >/dev/null 2>&1; then
    CONFIGURE_OPTIONS+=("--enable-metal")
else
    echo "Note: Apple's Metal compiler is not installed, so FFmpeg is built without the"
    echo "      yadif_videotoolbox filter. It needs Xcode and"
    echo "      xcodebuild -downloadComponent MetalToolchain"
    CONFIGURE_OPTIONS+=("--disable-metal")
fi

# No ffplay, which is the only part of FFmpeg that uses SDL, so SDL is not built.
# No documentation either: nothing installs the man pages.
execute ./configure "${CONFIGURE_OPTIONS[@]}" \
    --cc="$CC" \
    --cxx="$CXX" \
    --objcc="$CC" \
    --host-cc="$CC" \
    --disable-ffplay \
    --disable-doc \
    --disable-debug \
    --disable-shared \
    --enable-pthreads \
    --enable-static \
    --enable-version3 \
    --extra-cflags="${CFLAGS}" \
    --extra-ldflags="${LDFLAGS}" \
    --extra-libs="${EXTRALIBS}" \
    --pkgconfigdir="$WORKSPACE/lib/pkgconfig" \
    --pkg-config-flags="--static" \
    --prefix="${WORKSPACE}"

# On macOS, FFmpeg strips with "strip -x", which leaves the names of all global functions
# for the sake of shared libraries. These programs are static and do not need them. "make
# install" needs it too: it builds the Metal shaders again, and so links and strips again.
execute make -j "$MJOBS" STRIP=strip
execute make install STRIP=strip

verify_binary_type

echo ""
echo "Building done. The binaries are:"
echo "- ffmpeg: $WORKSPACE/bin/ffmpeg"
echo "- ffprobe: $WORKSPACE/bin/ffprobe"
echo "The full output of every build step, warnings included, is in $LOGS."
# ~ rather than $HOME: under sandbox-build, HOME points into the build directory.
echo "Nothing was installed. To install them for your user, without sudo:"
echo "  mkdir -p ~/.local/bin && cp \"$WORKSPACE\"/bin/{ffmpeg,ffprobe} ~/.local/bin/"
echo "~/.local/bin has to be on your PATH."

exit 0
