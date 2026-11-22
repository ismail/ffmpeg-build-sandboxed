build-ffmpeg, sandboxed
=======================

A trimmed copy of [markus-perl/ffmpeg-build-script](https://github.com/markus-perl/ffmpeg-build-script)
(MIT licence, see [LICENSE](LICENSE)), changed to build a **static** FFmpeg on **Apple Silicon Macs** inside
macOS's sandbox: downloads in one phase, the build in a second phase without network access, and
no writes outside the build directory in either. The **non-free and GPL codecs** are always
included (see https://ffmpeg.org/legal.html).

Only what that build uses is here: the script, its `src/` fragments, `sandbox-build`, the two
sandbox profiles, `homebrew-dep-install.sh` for the prerequisites, and `update-pins` to keep the
library versions current. The Dockerfiles, CI, web installers and contributor documentation of the
original are not.

## Changes from the original

* `sandbox-build` and the `--fetch-only` / `--offline` phases it runs, with FFmpeg's PGP
  signature always checked in between.
* GPL and non-free codecs always on, with no option to turn them off.
* Apple Silicon only. The Linux, Intel Mac, CUDA, VAAPI, AMF, Intel VPL and OpenCL code is
  removed, and so are `--full-static`, `--update` and the check for new releases of the original.
* The build tools come from Homebrew instead of being compiled from source: pkg-config (pkgconf),
  cmake, meson, ninja, autoconf, automake and libtool. nasm, yasm, m4, gettext and gperf are not
  needed on Apple Silicon. pkg-config is restricted to the build's own libraries.
* OpenSSL is the only TLS library; GnuTLS and `--tls` are removed.
* Libraries removed: openh264, rav1e, aom, vvenc, libvpx, xvidcore, twolame, opencore-amr, libtheora,
  openjpeg, openal, libopenmpt, libgme, libsnappy, libssh, libsrt, libzmq, zvbi, frei0r, LADSPA,
  LV2, VapourSynth, AviSynth, Vulkan and libplacebo. FFmpeg's own encoders and decoders cover
  most of them; see [Supported codecs and libraries](#supported-codecs-and-libraries) for what is
  built.
* xHE-AAC encoding with FFmpeg 9.1 and fdk-aac 3.0, and whisper.cpp always built with Metal.
* libjxl's highway and brotli fetched in phase 1 instead of by its `deps.sh` during the build.
* libcurl with HTTP/2 and HTTP/3, for FFmpeg 9.1's `libcurl` protocol.
* Parallel `make` for the packages that ran it single-threaded.
* No ffplay, and so no SDL: ffplay is the only part of FFmpeg that uses SDL, and FFmpeg does
  not support SDL3 yet. `ffmpeg` and `ffprobe` are unaffected.
* OpenSSL looks for CA certificates in `/etc/ssl`, where macOS keeps them. FFmpeg 9.1 verifies
  certificates by default, and with the original's workspace path every `https://` URL failed.
* `CFLAGS` is no longer exported to the library builds. The original exported it from the
  pkg-config and dav1d steps, which replaced autoconf's default `-O2`, so the libraries built
  after them were not optimized.

## Disclaimer And Data Privacy Notice

This script will download different packages with different licenses from various sources, which may track your usage.
These sources are out of control by the developers of this script. Also, this script creates a non-free and unredistributable binary.
By downloading and using this script, you are fully aware of this.

---

# Build on macOS

### 1. Install the prerequisites

With [Homebrew](https://brew.sh) installed:

```bash
$ ./homebrew-dep-install.sh
```

It installs Xcode's command line tools if they are missing, then
`brew install gnupg pkgconf cmake meson ninja autoconf automake libtool`, and imports FFmpeg's
release key `FCF986EA15E6E293A5644F10B4322F04D67658D8` into your gpg keyring. Running it again
only installs what is missing. build-ffmpeg checks for the tools before it starts. Homebrew's `ffmpeg` is not needed, and the build
does not use libraries installed by Homebrew.

### 2. Build

```bash
$ ./sandbox-build
# the binaries end up in sandbox-work/workspace/bin/
```

`sandbox-build` runs the same build in two phases under macOS's `sandbox-exec`:

1. **Fetch** — `build-ffmpeg --fetch-only`: looks up the FFmpeg release, downloads every
   archive and checks its pinned SHA-256. Nothing from the downloads is run or unpacked.
   Network access is allowed.
2. **Build** — `build-ffmpeg --build --offline`: extracts, configures and compiles
   everything. This is the phase that runs third-party configure scripts and build systems,
   and it has no network access at all.

In both phases nothing outside the build directory is writable, except the per-user temporary
and cache directories under `/private/var/folders` that clang and xcrun write to, and `~/.ssh`, `~/.gnupg`,
`~/.aws`, `~/.config/gh`, `~/.netrc` and `~/Library/Keychains` are unreadable. The profiles
are [sandbox/fetch.sb](sandbox/fetch.sb) and [sandbox/build.sb](sandbox/build.sb). They also
refuse to have a program started through LaunchServices (`open`), Apple Events or launchd,
because macOS would run it outside the sandbox. Before each phase, `sandbox-build` checks
that the profile actually confines writes, that `open` and `launchctl submit` fail inside it,
and, for the build, that the network is blocked.

Between the phases it checks FFmpeg's PGP signature with `gpg` and your keyring, and stops
unless it is a good signature from the FFmpeg release key
`FCF986EA15E6E293A5644F10B4322F04D67658D8`. So `gpg` and that key are required, and snapshots,
which are unsigned, cannot be built this way. Phase 2 then builds exactly the tarball fetched in
phase 1: its SHA-256 is recorded then and checked again.

Options other than `--dir=PATH`, `--fetch-only` and `--build-only` go to `build-ffmpeg` in
both phases. Nothing is installed: copy the binaries yourself. The build
directory defaults to `sandbox-work/` and must not contain the script, so the build cannot
change what the next fetch runs.

`--fetch-only` and `--offline` also work on their own, for example to fetch on one machine
and build in an isolated one. Run both with the same options.

### 3. Install

Nothing is installed by the sandboxed build, since that would write outside the build directory.
Copy the binaries yourself, for example:

```bash
$ sudo cp sandbox-work/workspace/bin/{ffmpeg,ffprobe} /usr/local/bin/
```

### Rebuilding

Every package that builds is recorded in `sandbox-work/packages/*.done`, so running
`sandbox-build` again continues where a failed build stopped. A package is rebuilt when its
pinned version changes, but not when only its build steps change. After replacing this script
with a newer copy, start the build from scratch and keep the downloads:

```bash
$ rm -rf sandbox-work/workspace sandbox-work/packages/*.done
$ ./sandbox-build
```

### Keeping it up to date

FFmpeg needs nothing: every fetch looks up the newest FFmpeg 9.x release on ffmpeg.org, and the
signature check covers it. A new major version (10.x) means changing `FFMPEG_MAJOR_VERSION` in
`src/00-header.sh`, usually together with build steps, so that is left to you.

The libraries are pinned, version and SHA-256, in `src/10-versions.sh`. `./update-pins` brings
the pins up to date:

1. Every pin this package shares with the original project is taken from its newest release,
   whose versions its CI has built together. `UPSTREAM` records which release that was.
2. nghttp2, nghttp3, ngtcp2 and curl, which the original does not build, are looked up on GitHub,
   and each new archive is downloaded once to compute its SHA-256.
3. libjxl's highway and brotli follow the commits that the pinned libjxl's `deps.sh` names.

When the original's release also changed how it builds a package whose version changes,
`update-pins` prints that change, since the new version may need it, but does not apply it:
`src/` holds this package's own changes, so build steps are merged by hand.

```bash
$ ./update-pins --check   # show what would change
$ ./update-pins           # change src/10-versions.sh
$ ./sandbox-build         # rebuild the packages whose version changed
```

`update-pins` needs `git` and `curl`, writes only `src/10-versions.sh` and `UPSTREAM`, and runs
nothing it downloads.

### Without the sandbox

`./build-ffmpeg --build` runs the same build in one go, with network access, the way the
original script does. It asks before installing the binaries into `/usr/local/bin`.

Hardware acceleration comes from [Video Toolbox](#video-toolbox).

---

# Build script options

```bash
Usage: build-ffmpeg [OPTIONS]
Options:
  -h, --help                     Display usage information
      --version                  Display version information
      --list-packages            List the packages in build order, with versions
  -b, --build                    Starts the build process
      --fetch-only               Download and verify every source the build needs, then stop.
                                 Nothing is extracted, configured or compiled. Give it the
                                 same options the build will get.
      --offline                  With --build: never use the network. Every source must
                                 already be in packages/, from --fetch-only.
                                 sandbox-build runs both phases in a macOS sandbox.
      --disable=NAME[,NAME...]   Do not build these libraries. Repeatable.
                                 --list-packages shows every name that can be disabled.
      --ffmpeg-version=VERSION   Build this FFmpeg release instead of the latest 9.x release.
                                 VERSION is a release number (e.g. 9.0.2), "latest",
                                 or "snapshot" for the current FFmpeg master.
                                 Default: the latest 9.x release, looked up at
                                 https://ffmpeg.org/releases/ at the start of every build.
                                 "latest" here is the newest release of any major version,
                                 not just 9.x. No release is checksum-verified;
                                 the library versions this script builds were chosen and
                                 tested against 9.x.
  -c, --cleanup                  Remove all working dirs
      --small                    Prioritize small size over speed and usability; don't build manpages
      --skip-install             Don't install the FFmpeg and FFprobe binaries to your system
      --auto-install             Install the FFmpeg and FFprobe binaries to your system
                                 Note: Without --skip-install or --auto-install the script will prompt you to install.
```

There is no option to rebuild dependencies: a package whose pinned version changed is
rebuilt automatically on the next build.

## Choosing the FFmpeg version

The script tracks a major FFmpeg release line rather than one pinned release: it currently
supports 9.x, set as `FFMPEG_MAJOR_VERSION` in `src/00-header.sh`. Every build starts by
looking up the highest 9.x release listed at <https://ffmpeg.org/releases/> and building
that, so a `9.0.3` released after this script's last update is picked up automatically,
with no script change needed. The version it found is printed before the build starts:

```
Looking up the latest FFmpeg 9.x release on https://ffmpeg.org/releases/ ...
Building FFmpeg 9.0.2, the latest 9.x release.
```

`--ffmpeg-version` overrides that lookup:

```bash
./build-ffmpeg --build --ffmpeg-version=latest   # newest release on ffmpeg.org, any major version
./build-ffmpeg --build --ffmpeg-version=8.1.2    # a specific release
./build-ffmpeg --build --ffmpeg-version=snapshot # current FFmpeg master
```

`latest` here is unrestricted - it takes the highest version listed at
<https://ffmpeg.org/releases/> regardless of major version, unlike the default which stays
on 9.x. `snapshot` downloads the current nightly archive of FFmpeg's master branch from
<https://ffmpeg.org/releases/ffmpeg-snapshot.tar.bz2>. The GitHub mirror is not consulted
for any of this: it publishes no GitHub releases, so there is nothing there to ask for.

No FFmpeg release is checksum-verified, pinned default or explicit override alike -
`src/10-versions.sh` carries no checksum for it, since there is no longer one fixed tarball
to describe. The library versions this script pins were picked and tested against 9.x, so
an explicit override to a different major version, or to `snapshot`, may not configure or
compile; the script says so before it starts, and a build that fails this way is worth
retrying without `--ffmpeg-version` before reporting it. A release version that does not
exist is rejected up front rather than an hour later, when the FFmpeg download happens.

## Leaving libraries out

`--disable` takes any package name from `--list-packages`, comma-separated or repeated:

```bash
./build-ffmpeg --build --disable=x265,libvmaf
./build-ffmpeg --build --disable=bluray --disable=curl
```

Two names stand for a group rather than one package, because disabling a single member of
these is never what anyone means:

| Group | Packages |
| --- | --- |
| `bluray` | libudfread, libbluray |
| `curl` | nghttp2, nghttp3, ngtcp2, curl |

Disabling a package also disables the ones that cannot build without it, and says so — for
example `--disable=libogg` takes libvorbis with it. That table only covers dependencies the
build blocks state explicitly; it is not a general solver, so it is still possible to disable
something another package quietly needs.

zlib, xz, bzip2 and OpenSSL cannot be disabled — they are marked `always built` in
`--list-packages`.

Names are validated before anything is built, so a typo costs a second rather than an hour.

## HTTP/2 and HTTP/3 (libcurl)

FFmpeg 9.1 added a `libcurl` protocol, an alternative to FFmpeg's own `http` protocol, which
speaks HTTP/1.1 only. The script builds libcurl with HTTP/2 (nghttp2) and HTTP/3 over QUIC
(ngtcp2 and nghttp3), statically and against the same OpenSSL as the rest of the build. With
an FFmpeg older than 9.1 none of this is built.

FFmpeg's `http` protocol stays the default. Use libcurl for one URL with a `libcurl:` prefix,
or for every `http://` and `https://` URL with `-prefer_libcurl 1`:

```bash
ffmpeg -i libcurl:https://example.com/video.mp4 ...
ffmpeg -prefer_libcurl 1 -i https://example.com/stream.m3u8 ...
```

HTTPS uses HTTP/2 when the server offers it. HTTP/3 has to be asked for, because libcurl only
tries it when told to: `-http_version 3` tries HTTP/3 and falls back to HTTP/2 or 1.1, and
`-http_version 3only` fails instead of falling back. `ffmpeg -h protocol=libcurl` lists the
other options.

Certificates are verified by default (`-tls_verify 1`), against the system trust store, the
one Keychain Access shows. `-ca_file` adds a CA bundle of your own.

Only HTTP and HTTPS are built into this libcurl, since they are the only schemes FFmpeg's
libcurl protocol accepts. `--disable=curl` leaves libcurl and its three libraries out.


Environment variables:

| Variable | Effect |
| --- | --- |
| `SKIPINSTALL=yes` | do not prompt for installing the binaries after the build |
| `NUMJOBS=n` | number of parallel jobs (default: all CPU cores) |

## Speech recognition (whisper.cpp)

Every build includes [whisper.cpp](https://github.com/ggml-org/whisper.cpp) and FFmpeg's
`af_whisper` filter, which turns speech into text (subtitles, `-f srt`, or JSON metadata) inside
a filter graph.

whisper.cpp is built with its Metal backend, so it runs on the GPU, with the CPU backend
(using Accelerate) as the fallback.

### Models are not included

No speech model is downloaded or installed. `af_whisper` takes the model as a runtime option
and the files are large — roughly 75 MB for `tiny` up to ~3 GB for `large-v3`:

```bash
# fetch a model once, with whisper.cpp's own script
git clone https://github.com/ggml-org/whisper.cpp
./whisper.cpp/models/download-ggml-model.sh base.en

# transcribe to SRT
ffmpeg -i input.mp4 -vn -af "aformat=sample_fmts=s16:sample_rates=16000:channel_layouts=mono,\
whisper=model=./whisper.cpp/models/ggml-base.en.bin:language=en:format=srt:destination=output.srt" \
    -f null -
```

`af_whisper` wants 16 kHz mono signed 16-bit audio, which is what the `aformat` above is for;
it passes the audio through unchanged and writes the transcription to `destination` (stdout
when empty) in `text`, `srt` or `json`. Run `ffmpeg -h filter=whisper` for the full option
list.

---

# Hardware acceleration

### Video Toolbox

[Apple API](https://developer.apple.com/documentation/videotoolbox) to access hardware-accelerated encoders/decoders.
Always available, nothing to install:

* Encoders and decoders
    * H264 `h264_videotoolbox`
    * H265 `hevc_videotoolbox`
    * ProRes `prores_videotoolbox`

---

# Supported codecs and libraries

* `x264`: H.264 Video Codec (MPEG-4 AVC)
* `x265`: H.265 Video Codec (HEVC)
* `libsvtav1`: SVT-AV1 encoder
* `libdav1d`: AV1 decoder from the VideoLAN and FFmpeg communities
* VP8 and VP9 are decoded by FFmpeg's own decoders. There is no VP8 or VP9 encoder; SVT-AV1
  encodes WebM.
* `fdk_aac`: Fraunhofer FDK AAC Codec, and with FFmpeg 9.1 or newer also its xHE-AAC encoder
  (`libfdk_xhe_aac`)
* `mp3`: MPEG-1 or MPEG-2 Audio Layer III (LAME)
* `opus`: Lossy audio coding format
* `ogg` and `vorbis`: Free, open container format and lossy audio compression format
* `webp`: Image format both lossless and lossy
* `libjxl`: JPEG XL image format
* `lcms2`: ICC profile support in the image decoders and the `iccdetect` and `iccgen` filters
* `libvmaf`: The `libvmaf` filter, which scores video quality against a reference
* `libmysofa`: SOFA HRTF reader for the `sofalizer` filter (binaural rendering)
* `rubberband`: Time stretching and pitch shifting for the `rubberband` filter
* `chromaprint`: Audio fingerprinting for the `chromaprint` muxer
* `libsoxr`: SoX Resampler Library
* `libzimg`: Scaling and colorspace conversion for the `zscale` filter
* `vid.stab`: Video stabilization for the `vidstabdetect` and `vidstabtransform` filters
* `libbluray`: The `bluray:` protocol, for reading Blu-ray playlists
* `openssl`: TLS for the `https` and `tls` protocols
* `libcurl`: The `libcurl` protocol (FFmpeg 9.1 or newer), HTTP and HTTPS with HTTP/2 and HTTP/3, see [HTTP/2 and HTTP/3](#http2-and-http3-libcurl)
* `libass`: Subtitle renderer for the `subtitles` and `ass` filters, so SRT and ASS subtitles can be burned into video.
  Built together with `fribidi` (bidirectional text), `harfbuzz` (text shaping), `libunibreak` (Unicode line
  breaking for CJK and Thai) and `fontconfig` (font lookup by name). The latter three also make `drawtext`
  accept `font=Helvetica` instead of only an explicit `fontfile=` path.
* `whisper`: whisper.cpp speech recognition for the `whisper` audio filter, with
  [Metal](#speech-recognition-whispercpp). No speech model is shipped.
* `libxml2`: XML parser required for the DASH and IMF demuxers
* `zlib`, `xz` and `bzip2`: compression libraries that several formats and protocols use

---
