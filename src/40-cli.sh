# shellcheck shell=bash
usage() {
    echo "Usage: $PROGNAME [OPTIONS]"
    echo "Options:"
    echo "  -h, --help                     Display usage information"
    echo "      --version                  Display version information"
    echo "      --list-packages            List the packages in build order, with versions"
    echo "  -b, --build                    Starts the build process"
    echo "      --fetch-only               Download and verify every source the build needs, then stop."
    echo "                                 Nothing is extracted, configured or compiled. Give it the"
    echo "                                 same options the build will get."
    echo "      --offline                  With --build: never use the network. Every source must"
    echo "                                 already be in packages/, from --fetch-only."
    echo "                                 sandbox-build runs both phases in a macOS sandbox."
    echo "      --disable=NAME[,NAME...]   Do not build these libraries. Repeatable."
    echo "                                 --list-packages shows every name that can be disabled."
    echo "      --ffmpeg-version=VERSION   Build this FFmpeg release instead of the latest $FFMPEG_MAJOR_VERSION.x release."
    echo "                                 VERSION is a release number, $FFMPEG_MINIMUM_VERSION or newer, or \"latest\"."
    echo "                                 Default: the latest $FFMPEG_MAJOR_VERSION.x release, looked up at"
    echo "                                 https://ffmpeg.org/releases/ at the start of every build."
    echo "                                 \"latest\" here is the newest release of any major version,"
    echo "                                 not just $FFMPEG_MAJOR_VERSION.x. No release is checksum-verified;"
    echo "                                 the library versions this script builds were chosen and"
    echo "                                 tested against $FFMPEG_MAJOR_VERSION.x."
    echo ""
}

# Picked out before the loop, wherever they appear on the command line, because they
# change how other options are handled while those are parsed: --ffmpeg-version asks
# ffmpeg.org whether the release exists.
for CLI_ARG in "$@"; do
    case $CLI_ARG in
    --fetch-only) FETCH_ONLY=true ;;
    --offline) OFFLINE=true ;;
    esac
done
if $FETCH_ONLY && $OFFLINE; then
    echo "Error: --fetch-only and --offline cannot be combined: the one downloads, the other must not."
    exit 1
fi

while (($# > 0)); do
    case $1 in
    -h | --help)
        usage
        exit 0
        ;;
    --version)
        echo "$SCRIPT_VERSION"
        exit 0
        ;;
    --list-packages)
        # Only recorded here. The listing itself happens in 90-build-order.sh,
        # where the package list is.
        LIST_PACKAGES=true
        shift
        ;;
    -b | --build)
        bflag='-b'
        shift
        ;;
    --fetch-only)
        # Already recorded by the pre-scan above. It is an action of its own, like
        # --build: the package list runs, and download() stops each package once its
        # archive is in packages/.
        bflag='-b'
        shift
        ;;
    --offline)
        # Already recorded by the pre-scan above. Only a modifier of --build.
        shift
        ;;
    --ffmpeg-version=*)
        FFMPEG_VERSION_EXPLICIT=true
        FFMPEG_VERSION_REQUEST="${1#*=}"
        if [ "$FFMPEG_VERSION_REQUEST" = "latest" ] && $OFFLINE; then
            # --offline cannot ask ffmpeg.org. --fetch-only, run with the same option, looked
            # it up and recorded the release it fetched.
            if ! FFMPEG_VERSION_REQUEST=$(fetch_state_value ffmpeg_version); then
                echo "Error: $FETCH_STATE_FILE does not say which FFmpeg release to build." >&2
                echo "Run $PROGNAME --fetch-only first, with the same options as this build." >&2
                # shellcheck disable=SC2034 # read by on_exit() in 30-helpers.sh
                SUPPRESS_FAILURE_REPORT=true
                exit 1
            fi
        elif [ "$FFMPEG_VERSION_REQUEST" = "latest" ]; then
            echo "Looking up the latest FFmpeg release on https://ffmpeg.org/releases/ ..."
            if ! FFMPEG_VERSION_REQUEST=$(latest_ffmpeg_version); then
                echo "Error: could not determine the latest FFmpeg release from https://ffmpeg.org/releases/." >&2
                echo "Pass an explicit version instead, e.g. --ffmpeg-version=$FFMPEG_MINIMUM_VERSION." >&2
                exit 1
            fi
            echo "Latest FFmpeg release: $FFMPEG_VERSION_REQUEST"
        fi

        if [[ ! "$FFMPEG_VERSION_REQUEST" =~ ^[0-9]+(\.[0-9]+)*$ ]]; then
            echo "Error: --ffmpeg-version accepts a release number such as 9.1.1 or \"latest\", not \"$FFMPEG_VERSION_REQUEST\"."
            exit 1
        fi
        if ! version_gte "$FFMPEG_VERSION_REQUEST" "$FFMPEG_MINIMUM_VERSION"; then
            echo "Error: this script builds FFmpeg $FFMPEG_MINIMUM_VERSION or newer, not $FFMPEG_VERSION_REQUEST."
            exit 1
        fi
        # sandbox-build checks the signature of the release that --fetch-only recorded, so no
        # other one may be built, even if its tarball is there from an earlier run.
        if $OFFLINE && FFMPEG_VERSION_FETCHED=$(fetch_state_value ffmpeg_version) &&
            [ "$FFMPEG_VERSION_FETCHED" != "$FFMPEG_VERSION_REQUEST" ]; then
            echo "Error: --fetch-only fetched FFmpeg $FFMPEG_VERSION_FETCHED last, not $FFMPEG_VERSION_REQUEST. Run it again with --ffmpeg-version=$FFMPEG_VERSION_REQUEST." >&2
            exit 1
        fi

        FFMPEG_VERSION="$FFMPEG_VERSION_REQUEST"
        FFMPEG_UNPINNED=true
        # VER_FFMPEG[0] is what --list-packages prints. VER_FFMPEG[1], the
        # checksum download() verifies against, is left at its empty default
        # from 10-versions.sh: there is no fixed tarball to checksum for an
        # explicit override - see verify_checksum.
        # shellcheck disable=SC2034 # read indirectly by download(), see 10-versions.sh
        VER_FFMPEG[0]="$FFMPEG_VERSION"

        # Fail here rather than after an hour of building dependencies: the
        # ffmpeg download is the very last step of the run. --offline cannot ask;
        # a release it does not have is reported when download() looks for it.
        if ! $OFFLINE && ! curl -L --fail --silent --head -o /dev/null "$(ffmpeg_tarball_url "$FFMPEG_VERSION")"; then
            echo "Error: FFmpeg $FFMPEG_VERSION is not available at $(ffmpeg_tarball_url "$FFMPEG_VERSION")." >&2
            echo "Check https://ffmpeg.org/releases/ for release numbers." >&2
            exit 1
        fi
        shift
        ;;
    --disable=*)
        # Split on commas so both --disable=a,b and --disable=a --disable=b work, and on
        # spaces so that "a b" is not taken for one name.
        # Validated in 90-build-order.sh, against the package list itself.
        DISABLE_ARG="${1#*=}"
        if [ -z "$DISABLE_ARG" ]; then
            echo "Error: --disable needs at least one name, e.g. --disable=fdk_aac."
            exit 1
        fi
        IFS=', ' read -r -a DISABLE_ARG_NAMES <<<"$DISABLE_ARG"
        DISABLE_REQUESTS+=("${DISABLE_ARG_NAMES[@]}")
        shift
        ;;
    *)
        echo "Unknown option: $1"
        usage
        exit 1
        ;;
    esac
done

if [ -z "$bflag" ] && ! $LIST_PACKAGES; then
    usage
    exit 1
fi

# --list-packages is a query, so it stops here: nothing below is needed to
# print the list, and creating packages/ and workspace/ or demanding a
# compiler would be a surprising side effect. Returning rather than exiting
# hands control back to the entry point, which goes on to source the package
# fragments; 90-build-order.sh prints the list once their VER_ arrays exist.
# It takes precedence over --build.
if $LIST_PACKAGES; then
    return 0
fi

# FFmpeg's configure splits its compiler flags at spaces, and would fail with "C compiler
# test failed" after everything else has been built.
case "$CWD" in
*[[:space:]]*)
    echo "Error: the path of the build directory contains a space, which FFmpeg's configure"
    echo "cannot handle: $CWD"
    echo "Use another one: sandbox-build --dir=PATH, or run build-ffmpeg from there."
    exit 1
    ;;
esac

# Not under --fetch-only, which runs nothing and whose sandbox refuses to.
if ! $FETCH_ONLY; then
    # configure compiles and runs test binaries in $TMPDIR. A read-only or noexec /tmp
    # makes it fail with "Sanity test failed" only at the FFmpeg step, so probe it now.
    _tmp_probe="${TMPDIR:-/tmp}/.ffbuild-probe.$$"
    if ! { printf '#!/bin/sh\nexit 0\n' >"$_tmp_probe" && chmod +x "$_tmp_probe" && "$_tmp_probe"; } 2>/dev/null; then
        export TMPDIR="$WORKSPACE/tmp"
        mkdir -p "$TMPDIR"
        echo "Note: ${_tmp_probe%/*} is not writable or executable, using $TMPDIR instead"
    fi
    rm -f "$_tmp_probe"
    unset _tmp_probe
fi

# One build at a time in a directory: a second one would extract and install over the first.
# The lock lasts until the last process that has the file open is gone, so a build that was
# left running when sandbox-build was killed still counts.
if ! exec 9>>"$CWD/.build.lock"; then
    echo "Error: cannot write to $CWD."
    exit 1
fi
if ! perl -MFcntl=:flock -e 'open(my $f, ">>&=", 9) or exit 1; exit(flock($f, LOCK_EX | LOCK_NB) ? 0 : 1)'; then
    echo "Error: another build is running in $CWD (process $(cat "$CWD/.build.lock"))."
    exit 1
fi
echo "$$" >"$CWD/.build.lock"

# Only now, so that --help, --version, --list-packages or a mistyped option leave the
# build.log of the last build alone.
start_build_logging
echo "ffmpeg-build-script v$SCRIPT_VERSION, sandboxed copy for Apple Silicon"
echo "==================================================================="
echo ""

# The tools the build runs, from Xcode and Homebrew. Checked here,
# before the FFmpeg version lookup, so a missing one is reported in a second.
# curl is only needed for downloads.
MISSING_TOOLS=""
for TOOL in make patch pkg-config cmake; do
    command_exists "$TOOL" || MISSING_TOOLS+=" $TOOL"
done
if ! $OFFLINE; then
    for TOOL in curl; do
        command_exists "$TOOL" || MISSING_TOOLS+=" $TOOL"
    done
fi
if [ -n "$MISSING_TOOLS" ]; then
    echo "Missing:$MISSING_TOOLS. Install them with ./homebrew-dep-install.sh, or:"
    echo "  brew install pkgconf cmake"
    echo "The others come with Xcode."
    exit 1
fi

# FFmpeg's yadif_videotoolbox filter needs it. FFmpeg's configure would stop without it too,
# but only after every library has been built.
if ! xcrun -sdk macosx metal -v >/dev/null 2>&1; then
    echo "Missing: Apple's Metal compiler. Install it with ./homebrew-dep-install.sh, or:"
    case $(xcode-select -p) in
    */CommandLineTools)
        echo "  install Xcode from the App Store, as the command line tools do not have it"
        echo "  sudo xcode-select -s /Applications/Xcode.app"
        ;;
    esac
    echo "  xcodebuild -downloadComponent MetalToolchain"
    exit 1
fi

# No --ffmpeg-version override: resolve the latest release of the major version
# this script supports, so a pinned FFMPEG_MAJOR_VERSION in 00-header.sh is all
# that ever needs bumping across an entire release line. Done here rather than
# earlier so it only runs for an actual build, never for --list-packages.
# --offline cannot look anything up and builds the
# release --fetch-only resolved and downloaded.
if ! $FFMPEG_VERSION_EXPLICIT; then
    if $OFFLINE; then
        if ! FFMPEG_VERSION_LOOKUP=$(fetch_state_value ffmpeg_version); then
            echo "Error: $FETCH_STATE_FILE does not say which FFmpeg release to build." >&2
            echo "Run $PROGNAME --fetch-only first, with the same options as this build." >&2
            # Not a broken build either, just a missing first step.
            # shellcheck disable=SC2034 # read by on_exit() in 30-helpers.sh
            SUPPRESS_FAILURE_REPORT=true
            exit 1
        fi
    else
        echo "Looking up the latest FFmpeg $FFMPEG_MAJOR_VERSION.x release on https://ffmpeg.org/releases/ ..."
        if ! FFMPEG_VERSION_LOOKUP=$(latest_ffmpeg_version "$FFMPEG_MAJOR_VERSION"); then
            echo "Error: could not determine the latest FFmpeg $FFMPEG_MAJOR_VERSION.x release from https://ffmpeg.org/releases/." >&2
            echo "Pass an explicit release instead, e.g. --ffmpeg-version=$FFMPEG_MINIMUM_VERSION." >&2
            # This is a network hiccup, not a broken build - report_failure's "please
            # file a bug" hint in on_exit() would be misleading here.
            # shellcheck disable=SC2034 # read by on_exit() in 30-helpers.sh
            SUPPRESS_FAILURE_REPORT=true
            exit 1
        fi
    fi
    FFMPEG_VERSION="$FFMPEG_VERSION_LOOKUP"
    FFMPEG_UNPINNED=true
    # shellcheck disable=SC2034 # read indirectly by download(), see 10-versions.sh
    VER_FFMPEG[0]="$FFMPEG_VERSION"
    if $OFFLINE; then
        echo "Building FFmpeg $FFMPEG_VERSION, the release --fetch-only resolved."
    elif $FETCH_ONLY; then
        echo "Fetching FFmpeg $FFMPEG_VERSION, the latest $FFMPEG_MAJOR_VERSION.x release."
    else
        echo "Building FFmpeg $FFMPEG_VERSION, the latest $FFMPEG_MAJOR_VERSION.x release."
    fi
fi

# --offline only works with what --fetch-only fetched, and which sources that is depends
# on the options. A mismatch is not fatal by itself - the build may still find all it
# needs - but if a source is missing, this is the likely reason.
if $OFFLINE; then
    FETCH_STATE_RECORDED_ARGS=$(fetch_state_value args)
    if [ "$FETCH_STATE_RECORDED_ARGS" != "$(fetch_state_args)" ]; then
        echo "Warning: --fetch-only ran with the options \"$FETCH_STATE_RECORDED_ARGS\","
        echo "         this build has \"$(fetch_state_args)\". If a source is missing, that is why."
    fi
fi

echo "Using $MJOBS make jobs simultaneously."

# Always built with the GPL and non-free libraries (x264, x265, fdk-aac and the rest). The
# result may be used but not redistributed - see https://ffmpeg.org/legal.html.
CONFIGURE_OPTIONS+=("--enable-nonfree" "--enable-gpl")
echo "With GPL and non-free codecs"

if $FFMPEG_UNPINNED; then
    echo ""
    if $OFFLINE; then
        echo "Note: FFmpeg $FFMPEG_VERSION is checked against the SHA-256 that --fetch-only"
        echo "      recorded when it downloaded the tarball."
    else
        echo "Note: FFmpeg $FFMPEG_VERSION is downloaded from ffmpeg.org without a checksum check,"
        echo "      since this script tracks the latest release of a major version rather than one"
        echo "      pinned tarball. If the build fails, try an older $FFMPEG_MAJOR_VERSION.x release"
        echo "      with --ffmpeg-version=X.Y.Z before reporting it."
    fi
    echo ""
fi

mkdir -p "$PACKAGES" "$LOGS"
# Create the workspace subdirectories up front. CFLAGS and LDFLAGS point at
# include/ and lib/ from the very first package, and a -L pointing at a
# non-existent directory makes configure tests fail on newer toolchains.
# Without this the build order silently depends on whichever package happens
# to be built first creating them.
mkdir -p "$WORKSPACE" "$WORKSPACE"/lib/pkgconfig "$WORKSPACE"/include "$WORKSPACE"/bin "$DONE"

# Not under --fetch-only: phase 2 of sandbox-build writes workspace/bin, and phase 1, which
# has network access, would then run whatever curl or shasum it left there.
if ! $FETCH_ONLY; then
    export PATH="${WORKSPACE}/bin:$PATH"
fi

# pkg-config (Homebrew's pkgconf) sees only what is built here. PKG_CONFIG_LIBDIR
# replaces its default search path, which would also find Homebrew's .pc files, and
# with them libraries that are not static and not part of macOS.
export PKG_CONFIG_LIBDIR="$WORKSPACE/lib/pkgconfig:$WORKSPACE/share/pkgconfig"
export PKG_CONFIG_PATH="$PKG_CONFIG_LIBDIR"
