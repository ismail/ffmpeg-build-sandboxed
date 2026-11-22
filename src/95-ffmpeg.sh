# shellcheck shell=bash
##
## FFmpeg
##

# --extra-version is appended to whatever version string ffmpeg derives for
# itself; on macOS it is what makes the version show up at all. See also the
# .git -> .git.bak dance below, which keeps ffmpeg from describing *this*
# repository instead of its own tree.
EXTRA_VERSION="${FFMPEG_VERSION}"

if ! $FETCH_ONLY && [ -d "$CWD/.git" ]; then
    echo -e "\nTemporarily moving .git dir to .git.bak to workaround ffmpeg build bug" #causing ffmpeg version number to be wrong
    mv "$CWD/.git" "$CWD/.git.bak"
    # Restored even when the build fails and exits early - by on_exit() in
    # 30-helpers.sh, which the entry point has installed as the EXIT trap.
fi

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
    # shellcheck disable=SC2034 # read indirectly by download(), see 10-versions.sh
    VER_FFMPEG[1]=$(cat "$FFMPEG_SHA_FILE")
elif $OFFLINE && [ -s "$PACKAGES/$FFMPEG_ARCHIVE" ]; then
    echo "Warning: no checksum was recorded for $FFMPEG_ARCHIVE, so it is used unverified."
fi

if $FETCH_ONLY; then
    # In a subshell like every package: under --fetch-only, download() ends with exit.
    (download "$(ffmpeg_tarball_url "$FFMPEG_VERSION")" "$FFMPEG_ARCHIVE") || exit 1
    if [ ! -s "$FFMPEG_SHA_FILE" ]; then
        if ! sha256_of "$PACKAGES/$FFMPEG_ARCHIVE" >"$FFMPEG_SHA_FILE"; then
            rm -f "$FFMPEG_SHA_FILE"
            exit 1
        fi
    fi

    # The release tarball's signature. Fetched but not checked here:
    # sandbox-build checks it between the phases with gpg and the user's keyring, and
    # stops unless it is a good signature from FFmpeg's release key. One attempt rather
    # than download_with_retries, because a missing signature is an answer, not a hiccup.
    FFMPEG_SIGNATURE="$PACKAGES/$FFMPEG_ARCHIVE.asc"
    if [ ! -s "$FFMPEG_SIGNATURE" ]; then
        if ! curl -L --fail --silent -o "$FFMPEG_SIGNATURE" "$(ffmpeg_tarball_url "$FFMPEG_VERSION").asc"; then
            rm -f "$FFMPEG_SIGNATURE"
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
    echo "Build without network access, with the same options:"
    echo "  $PROGNAME --build --offline $(fetch_state_args)"
    exit 0
fi

download "$(ffmpeg_tarball_url "$FFMPEG_VERSION")" "$FFMPEG_ARCHIVE"

# FFmpeg's configure autodetects these, and none is built here. Disabled so that it does not
# link a copy from macOS or Homebrew instead: bzlib is only for bzip2-compressed Matroska
# tracks, lzma only for LZMA-compressed TIFF.
CONFIGURE_OPTIONS+=("--disable-libcurl" "--disable-lzma" "--disable-bzlib")

# No ffplay, which is the only part of FFmpeg that uses SDL, so SDL is not built.
# --disable-sdl2 keeps configure from finding an SDL2 installed by Homebrew and linking it.
# No documentation either: nothing installs the man pages.
execute ./configure "${CONFIGURE_OPTIONS[@]}" \
    --disable-ffplay \
    --disable-sdl2 \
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
    --prefix="${WORKSPACE}" \
    --extra-version="${EXTRA_VERSION}"

execute make -j "$MJOBS"
execute make install

if [ -d "$CWD/.git.bak" ]; then
    mv "$CWD/.git.bak" "$CWD/.git"
fi

verify_binary_type

echo ""
echo "Building done. The binaries are:"
echo "- ffmpeg: $WORKSPACE/bin/ffmpeg"
echo "- ffprobe: $WORKSPACE/bin/ffprobe"
# ~ rather than $HOME: under sandbox-build, HOME points into the build directory.
echo "Nothing was installed. To install them for your user, without sudo:"
echo "  mkdir -p ~/.local/bin && cp \"$WORKSPACE\"/bin/{ffmpeg,ffprobe} ~/.local/bin/"
echo "~/.local/bin has to be on your PATH."

exit 0
