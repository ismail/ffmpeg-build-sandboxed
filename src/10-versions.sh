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
VER_DAV1D=("1.5.4" "a1d5b63d2d38ec9bd03acf643caa51fa22edd1e89c5a109c4807717216bbec07")
VER_SVTAV1=("4.3.0" "95ce8fc2381ba707e65ac8b9b2e165915bfbe9cd4d2f7b0f58d64ce31bd98f6d")
VER_X264=("0480cb05" "b336cdb04eeca5d15a53db323bc716fd7a1dae7bf19df0a8a41379d2d65e05d0")
VER_X265=("b81f650" "540de59b5004274f70a4fe229e86c7602d49b5b1a96112fd95a9dcdb5c9f1dc9")
# The bitbucket archive URL needs the full commit hash, VER_X265 is its short form.
X265_COMMIT=b81f650e21e8aacbe6a9ad04ce14aefc05b932c0
VER_LIBVPX=("1.17.0" "1020f184046187baa2985dbde38e0691f49c44088bca7a1842b0236c6081dc0a")
VER_VID_STAB=("1.1.2" "96db34d48a9e3aa13736a48744b56dfb76731ac9bb5193c716de8534c9fd709d")
VER_ZIMG=("3.0.6" "be89390f13a5c9b2388ce0f44a5e89364a20c1c57ce46d382b1fcc3967057577")
VER_LIBVMAF=("3.2.1" "5df7386911bc15fd1ca783132528748d219768ae4fc5f8e0b61184f041648092")

## audio library
VER_LAME=("4.0" "3df5124d5ad3a98312ffd7ba6a9b36230e4f8a3e66d3ce0f425e336c32d216eb")
VER_OPUS=("1.6.1" "6ffcb593207be92584df15b32466ed64bbec99109f007c82205f0194572411a1")
VER_LIBOGG=("1.3.6" "5c8253428e181840cd20d41f3ca16557a9cc04bad4a3d04cce84808677fa1061")
VER_LIBVORBIS=("1.3.7" "0e982409a9c3fc82ee06e08205b1355e5c6aa4c36bca58146ef399621b0ce5ab")
VER_FDK_AAC=("3.0.0" "70b95857b958fb8f794489307a87845dde4cc1fcea060f3f29f40e4b2fe16c82")
VER_SOXR=("0.1.3" "b111c15fdc8c029989330ff559184198c161100a59312f5dc19ddeb9b5a15889")
VER_LIBMYSOFA=("1.3.5" "f29508c335c83d8703f943ffc9ca783ac39aca84e851357f13a55af0f8143137")
VER_RUBBERBAND=("4.0.0" "24300f48a8014b7c863b573a9647e61b1b19b37875e2cdd92005e64c6424d266")
VER_CHROMAPRINT=("1.6.2" "7f92ea1141429b43f695a1ba56d5058132f89fae5f137ce705afc57734f6b5fa")

## image library
VER_LIBPNG=("1.6.59" "86a3e4b501f7f50e392c4e456ea158893e9a595b1c63eb88c7bb9f6cf8772dad")
VER_LCMS2=("2.20" "18ff5504fa9cc8a2b1f3591180d90ead16c8a2ea78e530523b46eab70e1ca6b9")
VER_LIBJXL=("0.13.0" "24d18c9af2d1f5a17730b3f8d3f70a5c16e5ac303f5d9d5fe9dc00cf7ca82af2")
# The two bundled dependencies libjxl's library needs, at the commits its deps.sh pins for
# the release above (build_libjxl checks that they still agree). Commits rather than
# tarballs because that is what upstream pins: fetch_git_commit fetches exactly that commit,
# and git checks everything it receives against the hash, so there is no separate checksum.
VER_LIBJXL_HIGHWAY=("457c891775a7397bdb0376bb1031e6e027af1c48" "")
VER_LIBJXL_BROTLI=("db24a98aed38a16de78cc05ca15cdd8dc2a0d92d" "")
VER_LIBWEBP=("1.6.0" "e4ab7009bf0629fd11982d4c2aa83964cf244cffba7347ecd39019a9e38c4564")

## other library
VER_FREETYPE2=("2.15.0" "93cd47eb719c325107f2d3cf087d06299e944c3b48a40b55537302304dea1dd5")
VER_NGHTTP2=("1.71.0" "c0f55121d88650e4b9227aec28cebaf664d2417ca60fe70be0f8d38829f52116")
VER_NGHTTP3=("1.19.0" "228e17f5cc3d4de7bfced9912bd09de30e7f45741cc47503cf88d3fa9209e155")
VER_NGTCP2=("1.26.0" "7804aa0fa1c39942ba322a90805824c37231f7675b08d0c3cc4332858a7b085e")
VER_CURL=("8.23.0" "8dadd7d2536a314f982ad05a651b713f426bf7d02cc2c76cffb9796f2218e6c5")

## text shaping and subtitle library
VER_LIBXML2=("2.15.4" "98087fd181d9070724f3fbc65c7377db03038eb92bd882374daff44940138821")
VER_FRIBIDI=("1.0.18" "1de5e8073d035388b71d0b2d452b1da1f8caeea8a7702997b401fe1b6250727f")
VER_HARFBUZZ=("15.1.0" "0fc7c565443a5f4be7da65ac5ee5bd737d9b158dc908708b7689a0a5796b0c8d")
VER_FONTCONFIG=("2.18.3" "4f7b554a38cdf78c033f666c8871f3749e14a094f65a07f630c91ed0b43d35e3")
VER_LIBUNIBREAK=("8.0.1" "ac0dcc96c395bc86ff7f86f6b91d8b45bc8c39db775f3f1e73f947a11520737b")
VER_LIBASS=("0.17.5" "2dca25c0e0c837ddf00b52011b3f82cac1e4ddd3ad018227806b0c2288864acc")
# libbluray's only mandatory dependency, and a separate package because it cannot be
# anything else: see the comment on build_libudfread.
VER_LIBUDFREAD=("1.2.0" "bb477cbd4cfbfc7787d9d05b71ee5e70430f5cfebf1297497f7e83547958050f")
VER_LIBBLURAY=("1.5.0" "f676408e91a5d321abf8b8d4dfdae36205c297dab5c54c3ec519639025f474a2")

## speech recognition
# whisper.cpp, for the af_whisper filter.
VER_WHISPER=("1.9.5" "ff1a9053feb509ff9d7729703355541ae9690073a6b1c40eb692c962e0dc1720")
