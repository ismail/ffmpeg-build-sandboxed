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
# xz, for liblzma. Note 5.6.0 and 5.6.1 carried the xz-utils backdoor (CVE-2024-3094);
# this is well past both, and the tarball is pinned by checksum like every other package.
VER_XZ=("5.8.4" "0014c7886930454fe8bd4228665b51af55eeae560ea135c9c4cd33f55b2591d9")
# 1.0.8 is the last release from sourceware and has been current since 2019; the successor
# repository at gitlab.com/bzip2/bzip2 has never tagged one.
VER_BZIP2=("1.0.8" "ab5a03176ee106d3f0fa90e381da478ddae405918153cca248e682cd0c4a2269")
VER_OPENSSL=("4.1.0" "2a54158eb6861c07cefc92f1a1d68b12d5ecc0883d53c61a092995b221c7d5fe")

## video library
VER_X264=("0480cb05" "b336cdb04eeca5d15a53db323bc716fd7a1dae7bf19df0a8a41379d2d65e05d0")
VER_X265=("b81f650" "540de59b5004274f70a4fe229e86c7602d49b5b1a96112fd95a9dcdb5c9f1dc9")
# The bitbucket archive URL needs the full commit hash, VER_X265 is its short form.
X265_COMMIT=b81f650e21e8aacbe6a9ad04ce14aefc05b932c0

## audio library
VER_LAME=("4.0" "3df5124d5ad3a98312ffd7ba6a9b36230e4f8a3e66d3ce0f425e336c32d216eb")
VER_FDK_AAC=("3.0.0" "70b95857b958fb8f794489307a87845dde4cc1fcea060f3f29f40e4b2fe16c82")
