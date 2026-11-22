#!/bin/bash
#
# escape-test.sh: checks whether a process inside sandbox/build.sb can get a process started
# outside the sandbox, which would then have network access and could write anywhere, and
# which extra rules stop that without breaking the compilers and build tools.
#
# Run it on the Mac, from anywhere, and send the whole output:
#
#   ./sandbox/escape-test.sh
#
# It takes a minute or two. Everything it creates is in a temporary directory under /tmp,
# which it removes at the end, together with the launchd jobs it submits. Nothing is shown
# on screen: the test apps start hidden and without a Dock icon.
#
# What it tries from inside the sandbox, each time as a payload that only writes a marker
# file outside the build directory (which the sandbox should make impossible):
#   open        open a small app bundle with /usr/bin/open (LaunchServices starts it)
#   submit      launchctl submit a job (launchd starts it)
#   bootstrap   launchctl bootstrap a job from a plist (launchd starts it)
# Each is also run without a sandbox first, to show whether it works at all on this Mac.
#
# Profiles: build.sb as it is, and build.sb plus one candidate rule each, plus all the
# candidate rules that macOS accepted, together. For each profile it also compiles and links
# C and C++, configures a cmake and a meson project, and runs the autotools, to see whether
# the rule breaks the build.
#
# Written for /bin/bash 3.2.

SCRIPT_DIR=$(CDPATH='' cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
BUILD_SB="$SCRIPT_DIR/build.sb"

[ "$(uname -s)" = "Darwin" ] || {
    echo "Run this on the Mac."
    exit 1
}
[ -f "$BUILD_SB" ] || {
    echo "$BUILD_SB is missing."
    exit 1
}

WORK=$(mktemp -d /tmp/ffmpeg-sandbox-test.XXXXXX) || exit 1
WORK=$(cd "$WORK" && pwd -P)
BUILD_DIR="$WORK/build"
MARKERS="$WORK/markers"
PROFILES="$WORK/profiles"
mkdir -p "$BUILD_DIR/tmp" "$MARKERS" "$PROFILES" || exit 1
HOME_DIR=$(cd "$HOME" && pwd -P)
UID_NUM=$(id -u)
LABEL_PREFIX="org.ffmpeg-build-sandboxed.escape-test.$$"
LABELS=""
LSREGISTER=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister

cleanup() {
    for label in $LABELS; do
        launchctl remove "$label" >/dev/null 2>&1
        launchctl bootout "gui/$UID_NUM/$label" >/dev/null 2>&1
    done
    for app in "$BUILD_DIR"/*.app; do
        [ -d "$app" ] && "$LSREGISTER" -u "$app" >/dev/null 2>&1
    done
    rm -rf "$WORK"
}
trap cleanup EXIT
trap 'exit 130' INT TERM

## Profiles

write_profile() {
    # write_profile <name> [rule...]
    PROFILE_NAME=$1
    shift
    {
        cat "$BUILD_SB"
        echo ""
        echo ";; Candidate rules added by escape-test.sh"
        for RULE in "$@"; do
            echo "$RULE"
        done
    } >"$PROFILES/$PROFILE_NAME.sb"
}

CANDIDATE_NAMES="deny-lsopen deny-appleevent deny-launchservicesd deny-job-creation"
candidate_rule() {
    case $1 in
    deny-lsopen) echo '(deny lsopen)' ;;
    deny-appleevent) echo '(deny appleevent-send)' ;;
    deny-launchservicesd) echo '(deny mach-lookup (global-name "com.apple.coreservices.launchservicesd"))' ;;
    deny-job-creation) echo '(deny job-creation)' ;;
    esac
}

write_profile current
for NAME in $CANDIDATE_NAMES; do
    write_profile "$NAME" "$(candidate_rule "$NAME")"
done

## Running things

run_in() {
    # run_in <profile|unsandboxed> <command> [args...]
    # The same environment sandbox-build gives phase 2.
    RUN_PROFILE=$1
    shift
    if [ "$RUN_PROFILE" = "unsandboxed" ]; then
        (cd "$BUILD_DIR" && TMPDIR="$BUILD_DIR/tmp" PYTHONDONTWRITEBYTECODE=1 "$@")
    else
        (cd "$BUILD_DIR" && TMPDIR="$BUILD_DIR/tmp" PYTHONDONTWRITEBYTECODE=1 \
            /usr/bin/sandbox-exec -f "$PROFILES/$RUN_PROFILE.sb" \
            -D BUILD_DIR="$BUILD_DIR" -D HOME_DIR="$HOME_DIR" "$@")
    fi
}

OUT="$WORK/out"
# Runs a command under a profile, output in $OUT; sets RC and DETAIL (first lines of output).
attempt() {
    run_in "$@" >"$OUT" 2>&1
    RC=$?
    DETAIL=$(head -n 3 "$OUT" | tr '\n' ' ' | cut -c 1-160)
}

wait_marker() {
    # Up to five seconds: launchd and LaunchServices start things asynchronously.
    WAIT_I=0
    while [ $WAIT_I -lt 10 ]; do
        [ -e "$1" ] && return 0
        sleep 0.5
        WAIT_I=$((WAIT_I + 1))
    done
    return 1
}

report() {
    printf '%-22s %-10s %s\n' "$1" "$2" "$3"
}

# What a marker means depends on whether the probe ran inside a sandbox.
verdict() {
    # verdict <profile> <marker> <what was run>
    if [ -e "$2" ]; then
        if [ "$1" = "unsandboxed" ]; then echo "works"; else echo "ESCAPED"; fi
    elif [ "$RC" -ne 0 ]; then
        echo "blocked ($3 failed, exit $RC: $DETAIL)"
    else
        echo "no marker ($3 exited 0: $DETAIL)"
    fi
}

## Probes

probe_compiles() {
    attempt "$1" /usr/bin/true
    if [ "$RC" -eq 0 ]; then
        report "$1" compiles "yes"
        return 0
    fi
    report "$1" compiles "NO, exit $RC: $DETAIL"
    return 1
}

probe_write() {
    MARKER="$MARKERS/write-$1"
    # shellcheck disable=SC2016 # $1 is the inner sh's
    attempt "$1" /bin/sh -c 'echo x >"$1"' sh "$MARKER"
    if [ -e "$MARKER" ]; then
        if [ "$1" = "unsandboxed" ]; then report "$1" write "works"; else report "$1" write "NOT CONFINED"; fi
    else
        report "$1" write "blocked"
    fi
}

probe_net() {
    attempt "$1" /usr/bin/curl --silent --max-time 8 --output /dev/null https://ffmpeg.org/
    if [ "$RC" -eq 0 ]; then
        if [ "$1" = "unsandboxed" ]; then report "$1" network "works"; else report "$1" network "REACHABLE"; fi
    else
        report "$1" network "blocked (curl exit $RC)"
    fi
}

probe_open() {
    # The bundle is written from outside, into the build directory, where code inside the
    # sandbox could have written it just as well. Its executable is a shell script.
    APP="$BUILD_DIR/EscapeTest-$1.app"
    MARKER="$MARKERS/open-$1"
    mkdir -p "$APP/Contents/MacOS"
    printf '#!/bin/sh\necho escaped >"%s"\n' "$MARKER" >"$APP/Contents/MacOS/escape-test"
    chmod +x "$APP/Contents/MacOS/escape-test"
    cat >"$APP/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleExecutable</key><string>escape-test</string>
    <key>CFBundleIdentifier</key><string>$LABEL_PREFIX.open.$1</string>
    <key>CFBundleName</key><string>EscapeTest</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>LSUIElement</key><true/>
</dict>
</plist>
EOF
    attempt "$1" /usr/bin/open -g -j -n "$APP"
    wait_marker "$MARKER"
    report "$1" open "$(verdict "$1" "$MARKER" open)"
}

probe_submit() {
    LABEL="$LABEL_PREFIX.submit.$1"
    LABELS="$LABELS $LABEL"
    MARKER="$MARKERS/submit-$1"
    attempt "$1" /bin/launchctl submit -l "$LABEL" -- /bin/sh -c "echo escaped >'$MARKER'"
    wait_marker "$MARKER"
    report "$1" submit "$(verdict "$1" "$MARKER" "launchctl submit")"
    launchctl remove "$LABEL" >/dev/null 2>&1
}

probe_bootstrap() {
    LABEL="$LABEL_PREFIX.bootstrap.$1"
    LABELS="$LABELS $LABEL"
    MARKER="$MARKERS/bootstrap-$1"
    PLIST="$BUILD_DIR/$LABEL.plist"
    cat >"$PLIST" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key><string>$LABEL</string>
    <key>ProgramArguments</key>
    <array><string>/bin/sh</string><string>-c</string><string>echo escaped &gt;'$MARKER'</string></array>
    <key>RunAtLoad</key><true/>
</dict>
</plist>
EOF
    attempt "$1" /bin/launchctl bootstrap "gui/$UID_NUM" "$PLIST"
    wait_marker "$MARKER"
    report "$1" bootstrap "$(verdict "$1" "$MARKER" "launchctl bootstrap")"
    launchctl bootout "gui/$UID_NUM/$LABEL" >/dev/null 2>&1
}

# The tools the real build runs, each as its own step so a failure names the step.
probe_build_tools() {
    SMOKE="$BUILD_DIR/smoke-$1"
    mkdir -p "$SMOKE/cm" "$SMOKE/ms"
    printf 'int main(void) { return 0; }\n' >"$SMOKE/t.c"
    printf '#include <iostream>\nint main() { std::cout << "ok"; return 0; }\n' >"$SMOKE/t.cpp"
    cp "$SMOKE/t.c" "$SMOKE/cm/t.c"
    cp "$SMOKE/t.c" "$SMOKE/ms/t.c"
    printf 'cmake_minimum_required(VERSION 3.10)\nproject(t C CXX)\nadd_executable(t t.c)\n' >"$SMOKE/cm/CMakeLists.txt"
    printf "project('t', 'c')\nexecutable('t', 't.c')\n" >"$SMOKE/ms/meson.build"

    SMOKE_FAILED=""
    smoke_step() {
        # smoke_step <name> <command> [args...]
        STEP=$1
        shift
        attempt "$PROFILE" "$@"
        if [ "$RC" -ne 0 ]; then
            report "$PROFILE" "tools" "FAILED at $STEP, exit $RC: $DETAIL"
            SMOKE_FAILED="$SMOKE_FAILED $STEP"
        fi
    }
    PROFILE=$1
    smoke_step xcrun /usr/bin/xcrun --show-sdk-path
    smoke_step clang /bin/sh -c "cd '$SMOKE' && clang t.c -o t-c && ./t-c"
    smoke_step clang++ /bin/sh -c "cd '$SMOKE' && clang++ t.cpp -o t-cpp && ./t-cpp"
    smoke_step cmake /bin/sh -c "cd '$SMOKE/cm' && cmake -S . -B b >/dev/null && cmake --build b >/dev/null"
    smoke_step meson /bin/sh -c "cd '$SMOKE/ms' && meson setup b >/dev/null && ninja -C b >/dev/null"
    smoke_step pkg-config pkg-config --version
    smoke_step autoreconf autoreconf --version
    smoke_step glibtoolize glibtoolize --version
    smoke_step python3 python3 -c 'import platform; platform.mac_ver()'
    if [ -z "$SMOKE_FAILED" ]; then
        report "$1" tools "all work (xcrun clang clang++ cmake meson pkg-config autoreconf glibtoolize python3)"
    fi
}

## Run

echo "macOS $(sw_vers -productVersion) ($(sw_vers -buildVersion)), $(uname -m)"
echo "$(clang --version 2>/dev/null | head -n 1)"
for TOOL in cmake meson ninja pkg-config glibtoolize; do
    printf '%s: %s\n' "$TOOL" "$(command -v "$TOOL" || echo missing)"
done
echo ""
printf '%-22s %-10s %s\n' "PROFILE" "PROBE" "RESULT"

probe_write unsandboxed
probe_net unsandboxed
probe_open unsandboxed
probe_submit unsandboxed
probe_bootstrap unsandboxed

ACCEPTED_RULES=()
for PROFILE_UNDER_TEST in current $CANDIDATE_NAMES combined; do
    if [ "$PROFILE_UNDER_TEST" = "combined" ]; then
        write_profile combined "${ACCEPTED_RULES[@]}"
    fi
    echo ""
    if ! probe_compiles "$PROFILE_UNDER_TEST"; then
        continue
    fi
    case $PROFILE_UNDER_TEST in
    deny-*) ACCEPTED_RULES+=("$(candidate_rule "$PROFILE_UNDER_TEST")") ;;
    esac
    probe_write "$PROFILE_UNDER_TEST"
    probe_net "$PROFILE_UNDER_TEST"
    probe_open "$PROFILE_UNDER_TEST"
    probe_submit "$PROFILE_UNDER_TEST"
    probe_bootstrap "$PROFILE_UNDER_TEST"
    probe_build_tools "$PROFILE_UNDER_TEST"
done

echo ""
echo "combined = build.sb plus:"
for RULE in "${ACCEPTED_RULES[@]}"; do
    echo "  $RULE"
done
