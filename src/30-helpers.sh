# shellcheck shell=bash
make_dir() {
    remove_dir "$1"
    if ! mkdir "$1"; then
        printf "\n Failed to create dir %s" "$1"
        exit 1
    fi
}

remove_dir() {
    if [ -d "$1" ]; then
        rm -rf "$1"
    fi
}

# The VER_ arrays live in src/10-versions.sh; these two map a build() package name
# onto one of its elements. The mapping is mechanical, so the name passed to build()
# and the array name must stay in sync or the checksum silently goes unchecked -
# --list-packages reports the ones that do not line up.
package_ver_var() {
    # package_ver_var <package-name> <index>
    # Maps a build() package name onto a reference to one element of its VER_
    # array: uppercase, non-alphanumerics become underscores. Element 0 is the
    # version, element 1 the SHA-256. Read the result with ${!ref}.
    PACKAGE_VER_VAR_NAME=$(printf '%s' "$1" | tr '[:lower:]' '[:upper:]')
    printf 'VER_%s[%s]' "${PACKAGE_VER_VAR_NAME//[^A-Z0-9]/_}" "$2"
}

package_sha_var() {
    # package_sha_var <package-name>
    # The checksum element, which is what download() verifies against.
    package_ver_var "$1" 1
}

sha256_of() {
    # sha256_of <file>
    # Prints the SHA-256 of the file, or fails if no tool to compute it is installed.
    if command_exists "sha256sum"; then
        sha256sum "$1" | awk '{print $1}'
    elif command_exists "shasum"; then
        shasum -a 256 "$1" | awk '{print $1}'
    else
        echo "Neither sha256sum nor shasum is available, cannot verify $1" >&2
        return 1
    fi
}

verify_checksum() {
    # verify_checksum <file> <expected-sha256>
    # An empty expectation means the package is not pinned yet, so verification
    # is skipped and this is a no-op.
    if [ -z "$2" ]; then
        return 0
    fi

    if ! ACTUAL_SHA=$(sha256_of "$1"); then
        return 1
    fi

    if [ "$ACTUAL_SHA" != "$2" ]; then
        echo "Checksum mismatch for $1" >&2
        echo "  expected: $2" >&2
        echo "  actual:   $ACTUAL_SHA" >&2
        return 1
    fi

    return 0
}

latest_ffmpeg_version() {
    # latest_ffmpeg_version [major]
    # Prints the highest release version listed at https://ffmpeg.org/releases/,
    # or fails if the index cannot be fetched or contains nothing usable. With
    # [major] given (e.g. "9"), only releases whose first version component
    # matches it are considered - this is how the script resolves the latest
    # release of the major version it supports (see FFMPEG_MAJOR_VERSION in
    # 00-header.sh) instead of jumping to a newer, untested major version.
    #
    # That directory listing is the canonical release index and needs nothing but
    # curl, which the script already requires. The GitHub mirror is not usable for
    # this: it publishes no GitHub releases at all, so
    # /repos/FFmpeg/FFmpeg/releases/latest answers 404, and the tags API is
    # rate limited to 60 requests an hour per IP for unauthenticated callers.
    #
    # The regexp only accepts purely numeric versions, which drops the release
    # candidates and the pre-1.0 names ("ffmpeg-0.4.9-pre1") that also live in
    # that directory. Comparison goes through version_gte rather than "sort -V"
    # because BSD sort on macOS has no -V.
    LATEST_FILTER_MAJOR="$1"
    # Retries cover the flaky fetches seen from CI runners; --show-error keeps the
    # cause visible, because --silent alone made those failures undiagnosable.
    LATEST_INDEX=$(curl -L --fail --silent --show-error --retry 5 --retry-delay 5 --retry-connrefused --retry-max-time 120 \
        --connect-timeout 10 --max-time 30 https://ffmpeg.org/releases/) || return 1

    LATEST_FOUND=""
    while read -r LATEST_CANDIDATE; do
        [ -n "$LATEST_CANDIDATE" ] || continue
        if [ -n "$LATEST_FILTER_MAJOR" ] && [[ "$LATEST_CANDIDATE" != "$LATEST_FILTER_MAJOR".* ]]; then
            continue
        fi
        if [ -z "$LATEST_FOUND" ] || version_gte "$LATEST_CANDIDATE" "$LATEST_FOUND"; then
            LATEST_FOUND="$LATEST_CANDIDATE"
        fi
    done <<<"$(printf '%s\n' "$LATEST_INDEX" |
        grep -oE 'ffmpeg-[0-9]+(\.[0-9]+)*\.tar\.gz' |
        sed -e 's/^ffmpeg-//' -e 's/\.tar\.gz$//')"

    if [ -z "$LATEST_FOUND" ]; then
        return 1
    fi

    printf '%s' "$LATEST_FOUND"
}

ffmpeg_tarball_url() {
    # ffmpeg_tarball_url <version>
    # Every release, pinned or not, comes from the same place latest_ffmpeg_version
    # discovers it - ffmpeg.org publishes no GitHub releases, so there is no
    # GitHub tag archive to fall back to.
    printf 'https://ffmpeg.org/releases/ffmpeg-%s.tar.gz' "$1"
}

download_with_retries() {
    # download_with_retries <url> <output-path> [expected-sha256]
    # --fail makes curl report an HTTP error instead of saving the error page as
    # if it were the requested file. A checksum mismatch counts as a failed
    # attempt, so a truncated or tampered mirror response is retried.
    # The file gets its name only when it is complete: any run that finds one by that
    # name takes it for a finished download, and this one can be interrupted.
    RETRY_COUNT=0

    # shellcheck disable=SC2086 # DOWNLOAD_MAX_RETRIES is an integer literal set in 20-globals.sh
    while [ $RETRY_COUNT -le $DOWNLOAD_MAX_RETRIES ]; do
        if [ $RETRY_COUNT -gt 0 ]; then
            echo "Retrying download (attempt $((RETRY_COUNT + 1))/$((DOWNLOAD_MAX_RETRIES + 1))) in 10 seconds..."
            sleep 10
        fi

        curl -L "${DOWNLOAD_CURL_OPTIONS[@]}" -o "$2.part" "$1"
        EXITCODE=$?

        if [ $EXITCODE -eq 0 ] && [ -s "$2.part" ]; then
            if verify_checksum "$2.part" "$3" && mv -f "$2.part" "$2"; then
                return 0
            fi
            echo "Discarding $2.part because it does not match its expected checksum."
            rm -f "$2.part"
        else
            echo "Failed to download $1 (Exitcode $EXITCODE or empty file)"
        fi

        RETRY_COUNT=$((RETRY_COUNT + 1))
    done

    return 1
}

apply_patches() {
    # apply_patches <package>
    # Applies patches/<package>/*.patch, in order, to the source in the current directory.
    # They are "git format-patch" files, ready for upstream or taken from there. -F0 and -N: a
    # patch that no longer fits exactly, or that the source already has, stops the build, so
    # that it is looked at when a version is bumped.
    for PATCH_FILE in "$SCRIPT_DIR/patches/$1"/*.patch; do
        execute patch -p1 -N -t -F0 -i "$PATCH_FILE"
    done
}

download() {
    # download url [filename[dirname]]
    # download url1[|sha256] url2[|sha256] ... [filename[dirname]]
    DOWNLOAD_PATH="$PACKAGES"
    DOWNLOAD_URLS=()
    DOWNLOAD_SHAS=()
    DOWNLOAD_SHA_EXPLICIT=()
    DOWNLOAD_FILE=""
    DOWNLOAD_DIR=""

    for ARG in "$@"; do
        case "$ARG" in
        http://* | https://* | ftp://*)
            DOWNLOAD_URLS+=("${ARG%%|*}")
            if [[ "$ARG" == *"|"* ]]; then
                DOWNLOAD_SHAS+=("${ARG#*|}")
                DOWNLOAD_SHA_EXPLICIT+=(1)
            else
                DOWNLOAD_SHAS+=("")
                DOWNLOAD_SHA_EXPLICIT+=(0)
            fi
            ;;
        *)
            if [ -z "$DOWNLOAD_FILE" ]; then
                DOWNLOAD_FILE="$ARG"
            elif [ -z "$DOWNLOAD_DIR" ]; then
                DOWNLOAD_DIR="$ARG"
            fi
            ;;
        esac
    done

    if [ "${#DOWNLOAD_URLS[@]}" -eq 0 ]; then
        echo "No download URL supplied." >&2
        exit 1
    fi

    if [ -z "$DOWNLOAD_FILE" ]; then
        DOWNLOAD_FILE="${DOWNLOAD_URLS[0]##*/}"
    fi

    if [[ "$DOWNLOAD_FILE" =~ tar. ]]; then
        TARGETDIR="${DOWNLOAD_FILE%.*}"
        TARGETDIR="${DOWNLOAD_DIR:-"${TARGETDIR%.*}"}"
    else
        TARGETDIR="${DOWNLOAD_DIR:-"${DOWNLOAD_FILE%.*}"}"
    fi

    # A source-specific checksum takes precedence. Plain URLs use the package
    # checksum, which keeps the existing single-checksum API unchanged.
    DOWNLOAD_SHA_VAR=$(package_sha_var "$CURRENT_PACKAGE_NAME")
    DOWNLOAD_PACKAGE_SHA="${!DOWNLOAD_SHA_VAR}"

    DOWNLOAD_FILE_NEEDS_DOWNLOAD=0
    if [ -f "$DOWNLOAD_PATH/$DOWNLOAD_FILE" ] && [ -s "$DOWNLOAD_PATH/$DOWNLOAD_FILE" ]; then
        echo "$DOWNLOAD_FILE has already been downloaded and is not empty."
        # A cached file is never deleted automatically: it may be a deliberately
        # placed local copy, and removing it would also destroy the evidence.
        DOWNLOAD_CACHE_VALID=0
        DOWNLOAD_CACHE_SHA_AVAILABLE=0
        for DOWNLOAD_INDEX in "${!DOWNLOAD_URLS[@]}"; do
            if [ "${DOWNLOAD_SHA_EXPLICIT[$DOWNLOAD_INDEX]}" -eq 1 ]; then
                DOWNLOAD_SHA="${DOWNLOAD_SHAS[$DOWNLOAD_INDEX]}"
            else
                DOWNLOAD_SHA="$DOWNLOAD_PACKAGE_SHA"
            fi

            # An unpinned fallback source says nothing about whether a cached file matches the
            # pinned primary source, so it cannot make the cache "valid" by itself. Only an
            # actual checksum match counts; when no source has a checksum at all, fall back to
            # the historical "cached and non-empty is good enough" behaviour below.
            if [ -z "$DOWNLOAD_SHA" ]; then
                continue
            fi

            DOWNLOAD_CACHE_SHA_AVAILABLE=1
            if verify_checksum "$DOWNLOAD_PATH/$DOWNLOAD_FILE" "$DOWNLOAD_SHA"; then
                DOWNLOAD_CACHE_VALID=1
                break
            fi
        done
        if [ "$DOWNLOAD_CACHE_VALID" -ne 1 ] && [ "$DOWNLOAD_CACHE_SHA_AVAILABLE" -eq 0 ]; then
            DOWNLOAD_CACHE_VALID=1
        fi
        if [ "$DOWNLOAD_CACHE_VALID" -ne 1 ]; then
            echo "The cached file $DOWNLOAD_PATH/$DOWNLOAD_FILE is corrupt or does not match the pinned version." >&2
            echo "Delete it and run the build again to download it anew." >&2
            exit 1
        fi
    else
        DOWNLOAD_FILE_NEEDS_DOWNLOAD=1
    fi

    if [ "$DOWNLOAD_FILE_NEEDS_DOWNLOAD" -eq 1 ] && $OFFLINE; then
        offline_missing "$DOWNLOAD_PATH/$DOWNLOAD_FILE" "${DOWNLOAD_URLS[0]}"
    fi

    if [ "$DOWNLOAD_FILE_NEEDS_DOWNLOAD" -eq 1 ]; then
        DOWNLOAD_OK=0
        for DOWNLOAD_INDEX in "${!DOWNLOAD_URLS[@]}"; do
            DOWNLOAD_URL="${DOWNLOAD_URLS[$DOWNLOAD_INDEX]}"
            if [ "${DOWNLOAD_SHA_EXPLICIT[$DOWNLOAD_INDEX]}" -eq 1 ]; then
                DOWNLOAD_SHA="${DOWNLOAD_SHAS[$DOWNLOAD_INDEX]}"
            else
                DOWNLOAD_SHA="$DOWNLOAD_PACKAGE_SHA"
            fi
            echo "Downloading $DOWNLOAD_URL as $DOWNLOAD_FILE"
            if download_with_retries "$DOWNLOAD_URL" "$DOWNLOAD_PATH/$DOWNLOAD_FILE" "$DOWNLOAD_SHA"; then
                DOWNLOAD_OK=1
                echo "... Done"
                break
            fi

            echo "Failed to download $DOWNLOAD_URL after $((DOWNLOAD_MAX_RETRIES + 1)) attempts."
            rm -f "$DOWNLOAD_PATH/$DOWNLOAD_FILE.part"
        done

        if [ "$DOWNLOAD_OK" -ne 1 ]; then
            echo "Failed to download all configured sources for $DOWNLOAD_FILE."
            exit 1
        fi
    fi

    # --fetch-only ends every package here: the archive is in $PACKAGES and verified, and
    # nothing in it has been extracted or run. fetch_package() runs build_<package> in a
    # subshell, so this exit ends that one package rather than the script. A package that
    # needs more files than its archive fetches them before calling download(), since
    # nothing after this point runs under --fetch-only.
    if $FETCH_ONLY; then
        exit 0
    fi

    make_dir "$DOWNLOAD_PATH/$TARGETDIR"

    if [[ "$DOWNLOAD_FILE" == *"patch"* ]]; then
        return
    fi

    if [ -n "$DOWNLOAD_DIR" ]; then
        if ! tar -xvf "$DOWNLOAD_PATH/$DOWNLOAD_FILE" -C "$DOWNLOAD_PATH/$TARGETDIR" 2>/dev/null >/dev/null; then
            echo "Failed to extract $DOWNLOAD_FILE"
            exit 1
        fi
    else
        if ! tar -xvf "$DOWNLOAD_PATH/$DOWNLOAD_FILE" -C "$DOWNLOAD_PATH/$TARGETDIR" --strip-components 1 2>/dev/null >/dev/null; then
            echo "Failed to extract $DOWNLOAD_FILE"
            exit 1
        fi
    fi

    echo "Extracted $DOWNLOAD_FILE"

    cd "$DOWNLOAD_PATH/$TARGETDIR" || {
        echo "Failed to cd into $DOWNLOAD_PATH/$TARGETDIR"
        exit 1
    }
}

offline_missing() {
    # offline_missing <path> <url>
    # The one way --offline reacts to a file that is not in $PACKAGES: stop and say so,
    # instead of trying the network and failing with a curl error.
    echo "Error: $1 has not been downloaded, and --offline does not download." >&2
    echo "It comes from $2" >&2
    echo "Run $PROGNAME --fetch-only first, with the same options as this build." >&2
    # A missing first step, not a broken build: no "please file a bug" from on_exit().
    # shellcheck disable=SC2034 # read by on_exit() in this fragment
    SUPPRESS_FAILURE_REPORT=true
    exit 1
}

fetch_package() {
    # fetch_package <package>
    # What --fetch-only runs in place of build_<package>: the same function, in a subshell,
    # with every build step stubbed out. What is left is the gates and the downloads, and
    # download() ends the subshell as soon as the archive is in $PACKAGES, so nothing from
    # a download is ever run.
    (
        # shellcheck disable=SC2317,SC2329 # called by the build_ function below
        execute() { :; }
        # shellcheck disable=SC2317,SC2329 # called by the build_ function below
        build_done() { :; }
        "build_$1"
    )
}

fetch_state_args() {
    # The options of this run that decide which sources are needed, in a canonical order,
    # so that --offline can tell whether it was given the ones --fetch-only saw. Options
    # that do not decide which sources are needed are left out.
    # shellcheck disable=SC2086 # split on purpose: INVOCATION_ARGS is the entry point's "$*"
    for FETCH_STATE_ARG in $INVOCATION_ARGS; do
        case $FETCH_STATE_ARG in
        --fetch-only | --offline | -b | --build) ;;
        *) printf '%s\n' "$FETCH_STATE_ARG" ;;
        esac
    done | sort | tr '\n' ' '
}

fetch_state_value() {
    # fetch_state_value <key>
    # Prints one value from the file --fetch-only writes, or fails if it is not recorded.
    if [ ! -f "$FETCH_STATE_FILE" ]; then
        return 1
    fi
    FETCH_STATE_LINE=$(grep "^$1=" "$FETCH_STATE_FILE" | head -n 1)
    if [ -z "$FETCH_STATE_LINE" ]; then
        return 1
    fi
    printf '%s' "${FETCH_STATE_LINE#*=}"
}

# The log execute() writes to, set by start_package_log().
PACKAGE_LOG=""

start_package_log() {
    # start_package_log <package> <version>
    # Starts the package's log over. Only called when the package is really built, so the
    # log of one that is skipped as already built stays the log of that build.
    PACKAGE_LOG="$LOGS/$1.log"
    {
        echo "$1 $2, $(date)"
        echo "macOS $(sw_vers -productVersion), $("$CXX" --version | head -n 1)"
        echo "workspace: $WORKSPACE"
    } >"$PACKAGE_LOG"
}

execute() {
    # execute <command> [args...]
    # Runs one build step. Everything it prints goes to the package's log, also when it
    # succeeds: a warning in a step that passes can be the only sign of a library that was
    # built wrong. The terminal and build.log get it only when the step fails.
    echo "$ $*"
    printf '\n$ %s\n' "$*" >>"$PACKAGE_LOG"
    STEP_LOG_START=$(wc -c <"$PACKAGE_LOG")

    "$@" >>"$PACKAGE_LOG" 2>&1

    # shellcheck disable=SC2181
    if [ $? -ne 0 ]; then
        tail -c "+$((STEP_LOG_START + 1))" "$PACKAGE_LOG"
        echo ""
        echo "Failed to Execute $*" >&2
        # shellcheck disable=SC2034 # read by report_failure() in this fragment
        LAST_FAILED_COMMAND="$*"
        exit 1
    fi
}

# Every cmake configure step gets a policy floor for old CMakeLists, and the isolation from
# Homebrew that PKG_CONFIG_LIBDIR gives pkg-config. Homebrew's cmake searches its own prefix
# for libraries and packages, and the find commands also derive prefixes from PATH, so a
# library Homebrew installed could stand in for one built here. /usr/local is ignored for the
# same reason. Ignoring the prefix also hides Homebrew's pkg-config from find_program, so
# FindPkgConfig is given it by path. The user package registry (~/.cmake/packages) is not
# read either.
CMAKE_IGNORED_PREFIXES="${HOMEBREW_PREFIX:-/opt/homebrew};/usr/local"
cmake() {
    if [[ "$1" == "--build" ]]; then
        command cmake "$@"
    else
        command cmake -DCMAKE_POLICY_VERSION_MINIMUM=3.5 \
            "-DCMAKE_IGNORE_PREFIX_PATH=$CMAKE_IGNORED_PREFIXES" \
            "-DPKG_CONFIG_EXECUTABLE=$(type -P pkg-config)" \
            -DCMAKE_FIND_USE_PACKAGE_REGISTRY=OFF "$@"
    fi
}

build_inputs() {
    # build_inputs <package> <version>
    # What a package's file in $DONE records and build() compares. The workspace path is part of
    # it because .pc files and some libraries contain it: after the build directory was moved,
    # they point to a place that is gone, or to another build.
    printf '%s, for macOS %s, in %s' "$2" "$MACOSX_DEPLOYMENT_TARGET" "$WORKSPACE"
    if [ -d "$SCRIPT_DIR/patches/$1" ]; then
        printf ', patches %s' "$(cat "$SCRIPT_DIR/patches/$1"/*.patch | sha256_of /dev/stdin)"
    fi
    echo ""
}

build() {
    echo ""
    if $FETCH_ONLY; then
        echo "fetching $1 - version $2"
    else
        echo "building $1 - version $2"
    fi
    echo "======================="
    CURRENT_PACKAGE_NAME=$1
    # shellcheck disable=SC2034 # read by download() callers in the package fragments
    CURRENT_PACKAGE_VERSION=$2

    # A mismatch always rebuilds: skipping it leaves the old library in workspace/,
    # and FFmpeg then links against something the script no longer requests.
    if [ -f "$DONE/$1" ]; then
        if grep -Fx "$(build_inputs "$1" "$2")" "$DONE/$1" >/dev/null; then
            echo "$1 version $2 already built. Remove $DONE/$1 to rebuild it."
            return 1
        fi
        echo "$1 was built with different inputs and will be rebuilt at $2"
    fi

    if ! $FETCH_ONLY; then
        # Before anything is installed over the old version. If this build fails halfway, the
        # workspace holds a mix that must not count as either.
        rm -f "$DONE/$1"
        start_package_log "$1" "$2"
    fi
    return 0
}

build_done() {
    build_inputs "$1" "$2" >"$DONE/$1"
}

# The binaries may load nothing but macOS's own libraries and frameworks. Anything else - a
# path under /opt/homebrew or /usr/local - is a library from outside the build that was
# picked up instead of the one built here, and the binary would not run on a Mac without it.
# They must also run at all: macOS kills a program whose signature stripping has broken.
verify_binary_type() {
    echo ""
    VERIFY_FAILED=false
    for VERIFY_BINARY in "$WORKSPACE/bin/ffmpeg" "$WORKSPACE/bin/ffprobe"; do
        if ! "$VERIFY_BINARY" -version >/dev/null 2>&1 || ! VERIFY_LIBS=$(otool -L "$VERIFY_BINARY"); then
            echo "Error: $VERIFY_BINARY is missing or does not run." >&2
            VERIFY_FAILED=true
            continue
        fi
        echo "${VERIFY_BINARY##*/}: $(file -b "$VERIFY_BINARY")"
        VERIFY_FOREIGN=$(printf '%s\n' "$VERIFY_LIBS" | tail -n +2 | awk '{print $1}' |
            grep -v -E '^/(usr/lib|System/Library)/')
        if [ -n "$VERIFY_FOREIGN" ]; then
            echo "Error: ${VERIFY_BINARY##*/} loads libraries that are not part of macOS:" >&2
            printf '%s\n' "$VERIFY_FOREIGN" | sed 's/^/  /' >&2
            VERIFY_FAILED=true
        fi
    done
    if $VERIFY_FAILED; then
        exit 1
    fi
    echo "Both run and load only macOS's own libraries."
}

##
## Build log and failure report
##

# The state of the log mirror and of the exit handling. Written here and in
# start_build_logging(), read by stop_build_logging()/on_exit()/report_failure()
# in this fragment and by the trap lines in the entry point.
# shellcheck disable=SC2034 # read by report_failure() and stop_build_logging()
BUILD_LOG=""
# shellcheck disable=SC2034 # read by stop_build_logging()
BUILD_LOG_FIFO_DIR=""
# shellcheck disable=SC2034 # read by stop_build_logging()
BUILD_TEE_PID=""
# shellcheck disable=SC2034 # set by the entry point's INT/TERM traps, read by on_exit()
USER_INTERRUPTED=false
# True from the first package on. Until then a non-zero exit is a wrong option or a missing
# tool, which has its own message, and not a failed build.
# shellcheck disable=SC2034 # set in 90-build-order.sh, read by on_exit()
BUILD_STARTED=false

start_build_logging() {
    # Mirrors everything the script prints into $CWD/build.log while keeping it
    # on the terminal: tee holds both ends. A FIFO rather than process
    # substitution, so stop_build_logging() can drain it deterministically -
    # "exec > >(tee ...) 2>&1" can lose its last lines, because bash exits
    # without waiting for the tee behind the redirection and the failure report
    # would be exactly those last lines.
    BUILD_LOG="$CWD/build.log"
    BUILD_LOG_FIFO_DIR=$(mktemp -d) || return 0
    if ! mkfifo "$BUILD_LOG_FIFO_DIR/log.fifo"; then
        rm -rf "$BUILD_LOG_FIFO_DIR"
        BUILD_LOG_FIFO_DIR=""
        return 0
    fi
    tee "$BUILD_LOG" <"$BUILD_LOG_FIFO_DIR/log.fifo" &
    BUILD_TEE_PID=$!
    exec >"$BUILD_LOG_FIFO_DIR/log.fifo" 2>&1
}

stop_build_logging() {
    if [ -z "$BUILD_TEE_PID" ]; then
        return
    fi
    # Closing both fds ends tee's input, so waiting for it guarantees the log
    # holds everything up to and including what was printed just before this.
    exec >&- 2>&-
    wait "$BUILD_TEE_PID"
    rm -rf "$BUILD_LOG_FIFO_DIR"
    BUILD_TEE_PID=""
}

report_failure() {
    echo ""
    echo "========================================================================"
    echo "The build failed."
    if [ -n "$CURRENT_PACKAGE_NAME" ]; then
        echo "Package being built: $CURRENT_PACKAGE_NAME $CURRENT_PACKAGE_VERSION"
    fi
    if [ -n "$LAST_FAILED_COMMAND" ]; then
        echo "Failed step: $LAST_FAILED_COMMAND"
        echo "Output of every step of this package: $PACKAGE_LOG"
    fi
    echo ""
    echo "The full build log is $BUILD_LOG. This is a modified copy of"
    echo "markus-perl/ffmpeg-build-script, so report problems with it here, not there."
    echo ""
    echo "-------------------- copy from here --------------------"
    echo "script:   ffmpeg-build-script v$SCRIPT_VERSION, sandboxed copy (FFmpeg $FFMPEG_VERSION)"
    echo "invoked:  $PROGNAME $INVOCATION_ARGS"
    echo "os:       macOS $(sw_vers -productVersion 2>/dev/null)"
    echo "arch:     $(uname -m)"
    echo "compiler: $("${CC:-cc}" --version 2>/dev/null | head -n 1)"
    echo "jobs:     $MJOBS"
    echo "--------------------- copy to here ---------------------"
}

# Single EXIT handler for every way the script can end: normal completion, a
# failed build step, Ctrl+C. The entry point installs it with "trap on_exit
# EXIT", so no fragment may set its own EXIT trap afterwards - it would replace
# this one, losing the log teardown.
on_exit() {
    EXIT_STATUS=$?
    # The bug-report hint is only for genuine failures of a supported build: an
    # interrupted run was stopped deliberately, an explicit --ffmpeg-version
    # (a release outside FFMPEG_MAJOR_VERSION.x) is a combination the
    # pinned library versions were never tested against - 40-cli.sh already tells
    # those users to retry with the default version before reporting anything -
    # and SUPPRESS_FAILURE_REPORT covers an early exit whose cause 40-cli.sh
    # already identified as external (e.g. the default FFmpeg version lookup
    # failing because ffmpeg.org could not be reached). The default build itself
    # (the latest FFMPEG_MAJOR_VERSION.x release) is still a supported build even
    # though FFMPEG_UNPINNED is set for it too, so this checks
    # FFMPEG_VERSION_EXPLICIT instead.
    if [ "$EXIT_STATUS" -ne 0 ] && $BUILD_STARTED && ! $USER_INTERRUPTED && ! $FFMPEG_VERSION_EXPLICIT && ! $SUPPRESS_FAILURE_REPORT; then
        report_failure
    fi
    stop_build_logging
    return "$EXIT_STATUS"
}

