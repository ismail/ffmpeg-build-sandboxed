# shellcheck shell=bash
##
## Build order
##
# The functions above are invoked in this order. They intentionally run in the
# current shell and not in a subshell: many of them mutate global state that
# later packages and the final FFmpeg configure depend on (CONFIGURE_OPTIONS,
# CFLAGS/LDFLAGS/CXXFLAGS, EXTRALIBS, PATH, the OPENSSL_* exports) and the
# working directory carries over from download() just like it did when these
# blocks were sequential top-level code. Isolating each package in a subshell
# would change behavior and is out of scope for this refactor.
PACKAGE_BUILD_ORDER=(
    ## compression and TLS
    zlib
    openssl

    ## video library
    x264
    x265

    ## audio library
    lame
    fdk_aac
)

##
## --disable
##
# Everything in PACKAGE_BUILD_ORDER can be turned off by name except the entries
# below, which other packages and FFmpeg itself link. Inverting the list this way -
# protect a few, allow the rest - means a package added later is disableable without
# anyone remembering to register it.
DISABLE_PROTECTED=" zlib openssl "

# --list-packages. Derives the version and checksum through the same helper
# download() uses, so a package whose VER_ array name has drifted out of sync
# with the name passed to build() shows up here as "MISSING" instead of being
# silently downloaded unverified.
if $LIST_PACKAGES; then
    echo "Packages in build order:"
    echo ""
    for PACKAGE in "${PACKAGE_BUILD_ORDER[@]}"; do
        LIST_VERSION_REF=$(package_ver_var "$PACKAGE" 0)
        LIST_SHA_REF=$(package_ver_var "$PACKAGE" 1)
        LIST_VERSION="${!LIST_VERSION_REF}"
        LIST_SHA="${!LIST_SHA_REF}"

        if [ -z "$LIST_VERSION" ]; then
            LIST_STATE="MISSING - no ${LIST_VERSION_REF%%[*} array"
            LIST_VERSION="?"
        elif [ -z "$LIST_SHA" ]; then
            LIST_STATE="not pinned"
        else
            LIST_STATE="pinned"
        fi

        case "$DISABLE_PROTECTED" in
        *" $PACKAGE "*) LIST_STATE="$LIST_STATE, always built" ;;
        esac

        printf '  %-22s %-28s %s\n' "$PACKAGE" "$LIST_VERSION" "$LIST_STATE"
    done
    echo ""
    echo "${#PACKAGE_BUILD_ORDER[@]} packages, then ffmpeg $FFMPEG_VERSION."
    echo ""
    echo "Every name above can be passed to --disable except those marked"
    echo "\"always built\"."
    exit 0
fi

# Rejects anything that is not a package before the build loop rather than during it, so
# that a typo costs a second instead of an hour.
DISABLED_PACKAGES=" "
if [ ${#DISABLE_REQUESTS[@]} -gt 0 ]; then
    for DISABLE_NAME in "${DISABLE_REQUESTS[@]}"; do
        case " ${PACKAGE_BUILD_ORDER[*]} " in
        *" $DISABLE_NAME "*) ;;
        *)
            echo "Error: --disable=$DISABLE_NAME is not a package. Run --list-packages for the names."
            exit 1
            ;;
        esac
        case "$DISABLE_PROTECTED" in
        *" $DISABLE_NAME "*)
            echo "Error: $DISABLE_NAME cannot be disabled - the build itself needs it."
            exit 1
            ;;
        esac
        case "$DISABLED_PACKAGES" in
        *" $DISABLE_NAME "*) ;;
        *) DISABLED_PACKAGES+="$DISABLE_NAME " ;;
        esac
    done
    echo "Disabled:$DISABLED_PACKAGES"
fi

# shellcheck disable=SC2034 # read by on_exit() in 30-helpers.sh
BUILD_STARTED=true
for PACKAGE in "${PACKAGE_BUILD_ORDER[@]}"; do
    case "$DISABLED_PACKAGES" in
    *" $PACKAGE "*) continue ;;
    esac
    if $FETCH_ONLY; then
        # The subshell in fetch_package() keeps the package's own CURRENT_PACKAGE_NAME
        # to itself, so set it here for report_failure().
        # shellcheck disable=SC2034 # read by report_failure() in 30-helpers.sh
        CURRENT_PACKAGE_NAME="$PACKAGE"
        # shellcheck disable=SC2034 # read by report_failure() in 30-helpers.sh
        CURRENT_PACKAGE_VERSION=""
        fetch_package "$PACKAGE" || exit 1
    else
        "build_${PACKAGE}"
    fi
done
