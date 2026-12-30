#!/bin/bash
#
# Installs what sandbox-build and build-ffmpeg need, then imports FFmpeg's release key.
# Run once before the first build. Running it again only installs what is missing.
#
#   Xcode           clang, make, git, curl. Not installed here, only checked for
#   Metal toolchain Apple's Metal compiler, a separate download for Xcode
#   Homebrew        gnupg pkgconf cmake
#   gpg keyring     FFmpeg's release signing key
#
# Written for /bin/bash 3.2, like build-ffmpeg.

FORMULAE="gnupg pkgconf cmake"
# "FFmpeg release signing key <ffmpeg-devel@ffmpeg.org>". Same value as in sandbox-build.
FFMPEG_SIGNING_KEY="FCF986EA15E6E293A5644F10B4322F04D67658D8"
KEYSERVER="hkps://keyserver.ubuntu.com"

die() {
    echo "homebrew-dep-install.sh: $*" >&2
    exit 1
}

[ "$(uname -s)" = "Darwin" ] || die "this is for macOS."

# The command line tools are not enough: the Metal compiler works only with Xcode.
case $(xcode-select -p 2>/dev/null) in
"" | */CommandLineTools)
    if [ -d /Applications/Xcode.app ]; then
        echo "Xcode is installed but not in use. Run this, then this script again:"
    else
        echo "Xcode is not installed. Install it from the App Store and open it once. Then run this,"
        echo "and this script again:"
    fi
    echo "  sudo xcode-select -s /Applications/Xcode.app"
    exit 1
    ;;
esac

if xcrun -sdk macosx metal -v >/dev/null 2>&1; then
    echo "Metal toolchain: already installed."
else
    echo "Downloading Apple's Metal toolchain ..."
    xcodebuild -downloadComponent MetalToolchain || die "the Metal toolchain could not be downloaded."
    xcrun -sdk macosx metal -v >/dev/null 2>&1 ||
        die "xcodebuild reported success, but the Metal compiler does not run."
fi

BREW_NOT_ON_PATH=false
if ! command -v brew >/dev/null 2>&1; then
    # A Homebrew that is installed but not on PATH yet, as right after its installer.
    if [ -x /opt/homebrew/bin/brew ]; then
        eval "$(/opt/homebrew/bin/brew shellenv)"
        BREW_NOT_ON_PATH=true
    else
        die "Homebrew is not installed. Install it from https://brew.sh and run this again."
    fi
fi

MISSING=""
for FORMULA in $FORMULAE; do
    brew list --formula "$FORMULA" >/dev/null 2>&1 || MISSING="$MISSING $FORMULA"
done
if [ -n "$MISSING" ]; then
    echo "Installing:$MISSING"
    # shellcheck disable=SC2086 # one word per formula
    brew install $MISSING || die "brew install failed."
else
    echo "Homebrew packages: all installed."
fi

# gpg was possibly installed a moment ago, so it is looked up again rather than assumed.
GPG=$(command -v gpg) || GPG="$(brew --prefix)/bin/gpg"
[ -x "$GPG" ] || die "gpg not found after installing gnupg."

if "$GPG" --list-keys "$FFMPEG_SIGNING_KEY" >/dev/null 2>&1; then
    echo "FFmpeg release key: already in your keyring."
else
    echo "Importing FFmpeg's release key from $KEYSERVER ..."
    # With a full fingerprint, gpg imports only the key that matches it.
    "$GPG" --keyserver "$KEYSERVER" --recv-keys "$FFMPEG_SIGNING_KEY" ||
        die "could not import the key. Try again later, or import $FFMPEG_SIGNING_KEY yourself."
    "$GPG" --list-keys "$FFMPEG_SIGNING_KEY" >/dev/null 2>&1 ||
        die "gpg reported success but the key $FFMPEG_SIGNING_KEY is not in the keyring."
fi

echo ""
if $BREW_NOT_ON_PATH; then
    # The eval above changed this script's PATH only. Without Homebrew on PATH, build-ffmpeg
    # finds neither gpg nor the build tools.
    echo "Done, but Homebrew is not on your PATH, which the build needs. Add it with"
    echo "  echo 'eval \"\$(/opt/homebrew/bin/brew shellenv)\"' >> ~/.zprofile"
    echo "then open a new terminal and build with: ./sandbox-build"
else
    echo "Done. Build with: ./sandbox-build"
fi
