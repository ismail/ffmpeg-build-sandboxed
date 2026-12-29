# shellcheck shell=bash
##
## Package versions and tarball SHA-256 checksums.
##
## One VER_<PACKAGE>=("<version>" "<sha256>") array per entry in
## PACKAGE_BUILD_ORDER, in the same order. <PACKAGE> is the name passed to
## build(), uppercased, with every non-alphanumeric character replaced by an
## underscore - download() derives the array name from it mechanically, so the
## two must stay in sync. Element 0 is the version, element 1 the checksum.
##
## The checksum is the one of the downloaded archive, not of its contents. An
## empty checksum means "not pinned yet" and skips verification for that
## download. Deliberately no associative arrays here: /bin/bash on macOS is
## still 3.2, where "declare -A" is a fatal error - indexed arrays are fine.
##
# Unpinned on purpose: the script tracks the latest FFMPEG_MAJOR_VERSION.x release
# rather than one fixed tarball, so there is no single checksum to pin here. See
# FFMPEG_MAJOR_VERSION in 00-header.sh and the resolution in 40-cli.sh.
# shellcheck disable=SC2034 # read indirectly by download(), see the note above
VER_FFMPEG=("$FFMPEG_VERSION" "")

## compression
VER_ZLIB=("1.4" "02dd159783677a749c04adbdd02b55b8a2bcc7e054f51b76b549199a916ad584")
VER_OPENSSL=("4.1.1" "70c2ff20924032ca78f1fb312dcc80f85e7c20c9c8f034a1b1be1a0fa65fb723")

## video library
VER_X264=("0480cb05" "b336cdb04eeca5d15a53db323bc716fd7a1dae7bf19df0a8a41379d2d65e05d0")
VER_X265=("4.4" "b33b181351b004994cc02a92b4d24f389c2d666caf5edb8a96a43422e0989aee")

## audio library
VER_LAME=("4.1" "9e429838b6f7d222c1c8b13aba22adf51a3dbb5e85ef835a1a9dc3d17967bb11")
VER_FDK_AAC=("3.0.0" "70b95857b958fb8f794489307a87845dde4cc1fcea060f3f29f40e4b2fe16c82")
