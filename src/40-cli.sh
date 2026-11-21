# shellcheck shell=bash
usage() {
    echo "Usage: $PROGNAME [OPTIONS]"
    echo "Options:"
    echo "  -h, --help                     Display usage information"
    echo "      --version                  Display version information"
    echo "      --update                   Update this script to the latest release and exit"
    echo "      --list-packages            List the packages in build order, with versions"
    echo "  -b, --build                    Starts the build process"
    echo "      --fetch-only               Download and verify every source the build needs, then stop."
    echo "                                 Nothing is extracted, configured or compiled. Give it the"
    echo "                                 same options the build will get."
    echo "      --offline                  With --build: never use the network. Every source must"
    echo "                                 already be in packages/, from --fetch-only. Nothing is"
    echo "                                 installed with brew, pip or cargo: meson, ninja and, for"
    echo "                                 rav1e, cargo-c are used only if already installed."
    echo "                                 sandbox-build runs both phases in a macOS sandbox."
    echo "      --disable=NAME[,NAME...]   Do not build these libraries. Repeatable."
    echo "                                 --list-packages shows every name that can be disabled."
    echo "      --ffmpeg-version=VERSION   Build this FFmpeg release instead of the latest $FFMPEG_MAJOR_VERSION.x release."
    echo "                                 VERSION is a release number (e.g. 9.0.2), \"latest\","
    echo "                                 or \"snapshot\" for the current FFmpeg master."
    echo "                                 Default: the latest $FFMPEG_MAJOR_VERSION.x release, looked up at"
    echo "                                 https://ffmpeg.org/releases/ at the start of every build."
    echo "                                 \"latest\" here is the newest release of any major version,"
    echo "                                 not just $FFMPEG_MAJOR_VERSION.x. No release is checksum-verified;"
    echo "                                 the library versions this script builds were chosen and"
    echo "                                 tested against $FFMPEG_MAJOR_VERSION.x."
    echo "      --tls=BACKEND              TLS backend for https/tls/dtls: gnutls or openssl"
    echo "                                 Default: openssl."
    echo "  -c, --cleanup                  Remove all working dirs"
    echo "      --small                    Prioritize small size over speed and usability; don't build manpages"
    echo "      --full-static              Build a full static FFmpeg binary (eg. glibc, pthreads etc...) **only Linux**"
    echo "                                 Note: Because of the NSS (Name Service Switch), glibc does not recommend static links."
    echo "      --skip-install             Don't install FFmpeg, FFprobe, and FFplay binaries to your system"
    echo "      --auto-install             Install FFmpeg, FFprobe, and FFplay binaries to your system"
    echo "                                 Note: Without --skip-install or --auto-install the script will prompt you to install."
    echo ""
}

echo "ffmpeg-build-script v$SCRIPT_VERSION"
echo "========================="
echo ""

# Picked out before the loop, wherever they appear on the command line, because they
# change how other options are handled while those are parsed: --ffmpeg-version asks
# ffmpeg.org whether the release exists, and --update downloads a new release.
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
    --update)
        if $OFFLINE; then
            echo "Error: --update downloads the latest release, which --offline rules out."
            exit 1
        fi
        # Exits either way: the tree on disk no longer matches the functions
        # this shell already sourced, so nothing may run after a successful
        # update.
        do_update
        exit $?
        ;;
    --list-packages)
        # Only recorded here. The VER_ arrays live next to their build_
        # functions, which are sourced after this fragment, so the listing
        # itself happens in 90-build-order.sh once they exist.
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
        if [ "$FFMPEG_VERSION_REQUEST" = "latest" ]; then
            if $OFFLINE; then
                echo "Error: --ffmpeg-version=latest has to ask ffmpeg.org, which --offline rules out."
                echo "Leave --ffmpeg-version out to build the release that --fetch-only resolved."
                exit 1
            fi
            echo "Looking up the latest FFmpeg release on https://ffmpeg.org/releases/ ..."
            if ! FFMPEG_VERSION_REQUEST=$(latest_ffmpeg_version); then
                echo "Error: could not determine the latest FFmpeg release from https://ffmpeg.org/releases/." >&2
                echo "Pass an explicit version instead, e.g. --ffmpeg-version=$FFMPEG_MAJOR_VERSION.0.0." >&2
                exit 1
            fi
            echo "Latest FFmpeg release: $FFMPEG_VERSION_REQUEST"
        fi

        if [ "$FFMPEG_VERSION_REQUEST" != "snapshot" ] &&
            [[ ! "$FFMPEG_VERSION_REQUEST" =~ ^[0-9]+(\.[0-9]+)*$ ]]; then
            echo "Error: --ffmpeg-version accepts a release number such as 9.0.2, \"latest\" or \"snapshot\", not \"$FFMPEG_VERSION_REQUEST\"."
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
            echo "Check https://ffmpeg.org/releases/ for release numbers, or use \"snapshot\"." >&2
            exit 1
        fi
        shift
        ;;
    --tls=*)
        TLS_BACKEND="${1#*=}"
        case $TLS_BACKEND in
        gnutls | openssl) ;;
        *)
            echo "Error: --tls accepts \"gnutls\" or \"openssl\", not \"$TLS_BACKEND\"."
            exit 1
            ;;
        esac
        shift
        ;;
    --disable=*)
        # Split on commas so both --disable=a,b and --disable=a --disable=b work.
        # Validated in 90-build-order.sh, against the package list itself.
        DISABLE_ARG="${1#*=}"
        if [ -z "$DISABLE_ARG" ]; then
            echo "Error: --disable needs at least one name, e.g. --disable=rav1e."
            exit 1
        fi
        IFS=',' read -r -a DISABLE_ARG_NAMES <<<"$DISABLE_ARG"
        DISABLE_REQUESTS+=("${DISABLE_ARG_NAMES[@]}")
        shift
        ;;
    -c | --cleanup)
        cflag='-c'
        shift
        ;;
    --full-static)
        if [[ "$OSTYPE" == "darwin"* ]]; then
            echo "Error: A full static binary can only be build on Linux."
            exit 1
        fi
        LDEXEFLAGS="-static -fPIC"
        CFLAGS+=" -fPIC"
        CXXFLAGS+=" -fPIC"
        shift
        ;;
    --small)
        CONFIGURE_OPTIONS+=("--enable-small" "--disable-doc")
        # shellcheck disable=SC2034 # read by the manpage install in 95-ffmpeg.sh
        MANPAGES=0
        shift
        ;;
    --skip-install)
        SKIPINSTALL=yes
        if [[ "$AUTOINSTALL" == "yes" ]]; then
            echo "Error: The option --skip-install cannot be used with --auto-install"
            exit 1
        fi
        shift
        ;;
    --auto-install)
        AUTOINSTALL=yes
        if [[ "$SKIPINSTALL" == "yes" ]]; then
            echo "Error: The option --auto-install cannot be used with --skip-install"
            exit 1
        fi
        shift
        ;;
    *)
        echo "Unknown option: $1"
        usage
        exit 1
        ;;
    esac
done

# The cleanup is deferred until the whole command line has been parsed and
# validated, so a typo cannot trigger destructive work.
if [ -n "$cflag" ]; then
    cleanup
fi

if [ -z "$bflag" ] && ! $LIST_PACKAGES; then
    if [ -z "$cflag" ]; then
        usage
        exit 1
    fi
    exit 0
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

# Needed by both check_for_script_update() below and the default FFmpeg version
# lookup further down, so it is checked here rather than with the other
# preflight tools near the end of this fragment. --offline uses neither.
if ! $OFFLINE && ! command_exists "curl"; then
    echo "curl not installed."
    exit 1
fi

# Best-effort, never fatal - see check_for_script_update() in 30-helpers.sh.
if ! $OFFLINE; then
    check_for_script_update
fi

# No --ffmpeg-version override: resolve the latest release of the major version
# this script supports, so a pinned FFMPEG_MAJOR_VERSION in 00-header.sh is all
# that ever needs bumping across an entire release line. Done here rather than
# earlier so it only runs for an actual build, never for --list-packages or a
# --cleanup-only invocation. --offline cannot look anything up and builds the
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
            echo "Pass an explicit release instead, e.g. --ffmpeg-version=$FFMPEG_MAJOR_VERSION.0.0." >&2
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

# OpenSSL is the default because libsrt and libssh are built against it, and neither
# has ever been built any other way in this script.
if [ -z "$TLS_BACKEND" ]; then
    TLS_BACKEND="openssl"
fi
echo "TLS backend: $TLS_BACKEND"

# These packages are built against the workspace OpenSSL and go away with it:
# libssh, whose cmake picks between OpenSSL, gcrypt and mbedTLS and has no GnuTLS
# backend at all, libsrt, whose GnuTLS backend does not compile against the
# pinned nettle (see build_srt), and the libcurl stack, which could use GnuTLS but
# is only built against OpenSSL here (see libcurl_stack_wanted). Said once here
# rather than as a surprise in the build log an hour later.
if [ "$TLS_BACKEND" = "gnutls" ]; then
    echo "Note: libssh (sftp://) will be skipped - it needs OpenSSL."
    echo "Note: libsrt will be skipped - its encryption layer needs OpenSSL."
    if ffmpeg_at_least "9.1"; then
        echo "Note: libcurl (HTTP/2 and HTTP/3) will be skipped - this script builds it against OpenSSL only."
    fi
fi

echo "whisper.cpp backend: $WHISPER_BACKEND"

if [ -n "$LDEXEFLAGS" ]; then
    echo "Start the build in full static mode."
fi

mkdir -p "$PACKAGES"
# Create the workspace subdirectories up front. CFLAGS and LDFLAGS point at
# include/ and lib/ from the very first package, and a -L pointing at a
# non-existent directory makes configure tests fail on newer toolchains.
# Without this the build order silently depends on whichever package happens
# to be built first creating them.
mkdir -p "$WORKSPACE" "$WORKSPACE"/lib/pkgconfig "$WORKSPACE"/include "$WORKSPACE"/bin

export PATH="${WORKSPACE}/bin:$PATH"

PKG_CONFIG_PATH="$WORKSPACE/lib/pkgconfig"
# Only Intel macOS skips the host dirs: its Homebrew installs into /usr/local and
# collides with the workspace prefix. Silicon Homebrew lives in /opt/homebrew, which
# is on neither list, so it keeps them.
if ! $MACOS_INTEL; then
    # The Debian/Ubuntu multiarch directory, e.g. x86_64-linux-gnu or aarch64-linux-gnu. This
    # used to be hardcoded to x86_64-linux-gnu, which meant that on an arm64 Linux host none of
    # the system .pc files were on the search path at all: build_pkg_config configures its own
    # pkg-config with --with-pc-path pointing at the workspace, so PKG_CONFIG_PATH is the only
    # way system packages are ever found. Every library this script probes for rather than
    # builds - libva in build_vaapi, alsa in build_openal, libpulse in build_libpulse - silently
    # failed its check and disabled itself on arm64, with no message. Ask the compiler rather
    # than deriving it from uname: it is the same value dpkg-architecture reports, and it stays
    # empty on distributions that do not use multiarch, where the plain /usr/lib entries below
    # are what matches. Computed inside the guard because nothing outside it reads the value.
    MULTIARCH_DIR="$("${CC:-cc}" -print-multiarch 2>/dev/null)"
    if [ -n "$MULTIARCH_DIR" ]; then
        PKG_CONFIG_PATH+=":/usr/local/lib/${MULTIARCH_DIR}/pkgconfig:/usr/lib/${MULTIARCH_DIR}/pkgconfig"
    fi
    PKG_CONFIG_PATH+=":/usr/local/lib/pkgconfig:/usr/local/share/pkgconfig"
    PKG_CONFIG_PATH+=":/usr/lib/pkgconfig:/usr/share/pkgconfig:/usr/lib64/pkgconfig"
fi
export PKG_CONFIG_PATH

if ! command_exists "make"; then
    echo "make not installed."
    exit 1
fi

if ! command_exists "g++"; then
    echo "g++ not installed."
    exit 1
fi

if ! command_exists "cargo"; then
    echo "cargo not installed. rav1e encoder will not be available."
fi

if ! command_exists "python3"; then
    echo "python3 command not found. Lv2 filter and dav1d decoder will not be available."
fi
