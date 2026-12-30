# shellcheck shell=bash
# This fragment exists to define the globals the later fragments read, and each
# fragment is linted on its own, so a global consumed elsewhere looks unused
# here. The SC2034 disables are per-assignment rather than file-wide on purpose:
# a blanket one would also hide a global that has become genuinely dead.

# This copy builds on Apple Silicon Macs only. A terminal running under Rosetta reports
# x86_64 and would build Intel binaries with code paths that were removed from here.
if [[ "$OSTYPE" != "darwin"* ]]; then
    echo "This script builds on macOS only."
    exit 1
fi
if [ "$(uname -m)" != "arm64" ]; then
    if [ "$(sysctl -n sysctl.proc_translated 2>/dev/null)" = "1" ]; then
        echo "This terminal runs under Rosetta. Run the script from a native (arm64) terminal."
    else
        echo "This script builds on Apple Silicon Macs only."
    fi
    exit 1
fi

CWD=$(pwd)
# shellcheck disable=SC2034 # $PACKAGES is read by later fragments
PACKAGES="$CWD/packages"
WORKSPACE="$CWD/workspace"
# One file per package that is built and installed in the workspace, see build(). They are in
# it so that deleting the workspace also forgets what was in it.
# shellcheck disable=SC2034 # $DONE is read by later fragments
DONE="$WORKSPACE/done"
# One log per package with everything its build steps printed, see execute().
# shellcheck disable=SC2034 # $LOGS is read by later fragments
LOGS="$CWD/logs"
# Every package builds with the flags its own build system chooses. Compiler settings
# exported by the calling shell - a CFLAGS or LDFLAGS from ~/.zshrc, a CC pointing at
# Homebrew's gcc, a CPATH or LIBRARY_PATH that adds Homebrew's headers and libraries, a
# CMAKE_GENERATOR that writes no Makefile - would otherwise reach every one of them.
unset CC CXX CPP OBJC CFLAGS CXXFLAGS CPPFLAGS OBJCFLAGS LDFLAGS LIBS \
    CPATH C_INCLUDE_PATH CPLUS_INCLUDE_PATH OBJC_INCLUDE_PATH LIBRARY_PATH SDKROOT \
    AR AS LD NM RANLIB STRIP MAKEFLAGS CONFIG_SITE \
    CMAKE_PREFIX_PATH CMAKE_GENERATOR CMAKE_TOOLCHAIN_FILE CMAKE_BUILD_TYPE
# Not exported: these go to FFmpeg's configure only, as --extra-cflags and --extra-ldflags,
# which add to FFmpeg's own flags. They make it find the zlib built here.
# shellcheck disable=SC2034 # $CFLAGS is read by later fragments
CFLAGS="-I$WORKSPACE/include"
# shellcheck disable=SC2034 # $LDFLAGS is read by later fragments
LDFLAGS="-L$WORKSPACE/lib"
# shellcheck disable=SC2034 # $EXTRALIBS is read by later fragments
EXTRALIBS="-ldl -lpthread -lm -lz -liconv"
# Video Toolbox is always there on macOS. The package functions add the rest.
CONFIGURE_OPTIONS=("--enable-videotoolbox")
# Names passed to --disable, as given on the command line. They are checked in
# 90-build-order.sh, the first point where PACKAGE_BUILD_ORDER exists.
# shellcheck disable=SC2034 # $DISABLE_REQUESTS is read by later fragments
DISABLE_REQUESTS=()
# True once the FFmpeg version to build has been resolved to an actual release -
# either the latest FFMPEG_MAJOR_VERSION.x release (the default, resolved in
# 40-cli.sh) or an explicit --ffmpeg-version override. Either way there is no
# single tarball to keep a checksum for in 10-versions.sh, so everything that is
# louder about an unverified download hangs off this flag.
# shellcheck disable=SC2034 # $FFMPEG_UNPINNED is read by later fragments
FFMPEG_UNPINNED=false
# True once --ffmpeg-version has been passed explicitly, so 40-cli.sh knows not to
# also resolve the default "latest FFMPEG_MAJOR_VERSION.x release".
# shellcheck disable=SC2034 # $FFMPEG_VERSION_EXPLICIT is read by later fragments
FFMPEG_VERSION_EXPLICIT=false
# shellcheck disable=SC2034 # $LIST_PACKAGES is read by later fragments
LIST_PACKAGES=false
# --fetch-only downloads and verifies every source this build configuration needs and
# stops before anything is extracted or compiled. --offline builds from what it left in
# packages/ and never touches the network. Splitting the two is what lets sandbox-build
# run the build itself without network access. Both are picked out of the command line
# before the option loop in 40-cli.sh, because they change how some options are parsed.
# shellcheck disable=SC2034 # $FETCH_ONLY is read by later fragments
FETCH_ONLY=false
# shellcheck disable=SC2034 # $OFFLINE is read by later fragments
OFFLINE=false
# What --fetch-only leaves for --offline: the FFmpeg release it resolved, the name of
# its archive, and the options it was run with.
# shellcheck disable=SC2034 # $FETCH_STATE_FILE is read by later fragments
FETCH_STATE_FILE="$PACKAGES/fetch-only.state"
# shellcheck disable=SC2034 # $CURRENT_PACKAGE_NAME is read by later fragments
CURRENT_PACKAGE_NAME=""
# shellcheck disable=SC2034 # $CURRENT_PACKAGE_VERSION is read by later fragments
CURRENT_PACKAGE_VERSION=0
# shellcheck disable=SC2034 # $DOWNLOAD_MAX_RETRIES is read by later fragments
DOWNLOAD_MAX_RETRIES=2
# Redirects stay on https. A server that does not answer, or stops sending for a minute, counts
# as a failed attempt.
# shellcheck disable=SC2034 # $DOWNLOAD_CURL_OPTIONS is read by later fragments
DOWNLOAD_CURL_OPTIONS=(--fail --silent --proto-redir '=https' --connect-timeout 20 --speed-limit 1 --speed-time 60)
# Set right before an early, pre-build exit (e.g. the default FFmpeg version
# lookup failing) whose cause is external - a network hiccup, not a script bug -
# so on_exit() in 30-helpers.sh knows not to print the "please file a bug" hint.
# shellcheck disable=SC2034 # $SUPPRESS_FAILURE_REPORT is read by later fragments
SUPPRESS_FAILURE_REPORT=false

# Version comparison function
# Returns: 0 if v1 >= v2, 1 otherwise
version_gte() {
    local ver1="$1"
    local ver2="$2"

    # Handle empty/invalid inputs
    if [[ -z "$ver1" || -z "$ver2" ]]; then
        return 1
    fi

    # Split versions into components
    local IFS='.'
    read -ra V1 <<<"$ver1"
    read -ra V2 <<<"$ver2"

    local max_len=${#V1[@]}
    [[ ${#V2[@]} -gt $max_len ]] && max_len=${#V2[@]}

    for ((i = 0; i < max_len; i++)); do
        local n1="${V1[i]:-0}"
        local n2="${V2[i]:-0}"

        # Strip pre-release suffixes for comparison (e.g., "a1", "rc1")
        n1="${n1%%[a-z]*}"
        n2="${n2%%[a-z]*}"

        # Compare numeric portions
        if ((n1 > n2)); then
            return 0
        elif ((n1 < n2)); then
            return 1
        fi

        # Handle suffixes (release candidates, pre-releases)
        if [[ "$n1" == *[a-z]* && "$n2" != *[a-z]* ]]; then
            return 1 # n1 has suffix, so it's less than stable n2
        elif [[ "$n2" == *[a-z]* && "$n1" != *[a-z]* ]]; then
            return 0 # n2 has suffix, so n1 is greater
        fi

        # Strip leading zeros and compare remaining parts
        n1="${n1#0}" || n1=0
        n2="${n2#0}" || n2=0
    done

    return 0 # Versions are equal or unknown
}

# An executable on PATH. type -P skips shell functions, such as the cmake wrapper in
# 30-helpers.sh, which "command -v" would report instead.
command_exists() {
    [ -n "$(type -P "$1")" ]
}

# Apple's clang, by path: a gcc or another clang can come first on PATH, and the configure
# scripts look for gcc. /usr/bin/clang exists on every Mac, but works only with Xcode or its
# command line tools. 40-cli.sh checks for the part that only Xcode has.
if ! xcode-select -p >/dev/null 2>&1; then
    echo "clang is not installed. Install Xcode from the App Store, then run ./homebrew-dep-install.sh."
    exit 1
fi
export CC=/usr/bin/clang CXX=/usr/bin/clang++
# sandbox-build gives xcrun, which /usr/bin/clang and the other tools ask for their real path, a
# cache of its own. The first lookup in an empty one prints messages about services that the
# sandbox refuses. Made here, so that no configure script takes them for compiler warnings.
xcrun --find clang++ >/dev/null 2>&1
echo "macOS $(sw_vers -productVersion), $("$CXX" --version | head -n 1)"
export MACOSX_DEPLOYMENT_TARGET=27.0

# NUMJOBS overrides the number of CPU cores.
# shellcheck disable=SC2034 # $MJOBS is read by later fragments
MJOBS="${NUMJOBS:-$(sysctl -n hw.ncpu)}"

# Apple's libtool, for combining static libraries (build_x265).
# shellcheck disable=SC2034 # $MACOS_LIBTOOL is read by later fragments
MACOS_LIBTOOL=/usr/bin/libtool
