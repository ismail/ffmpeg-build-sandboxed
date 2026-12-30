build-ffmpeg, sandboxed
=======================

> [!WARNING]
> **Do not distribute the `ffmpeg` and `ffprobe` that you build with this.** They are for your own
> use only: their licences do not allow anyone to pass them on, not even for free. See
> [Do not distribute the binaries](#do-not-distribute-the-binaries).

A trimmed copy of [markus-perl/ffmpeg-build-script](https://github.com/markus-perl/ffmpeg-build-script)
(MIT licence, see [LICENSE](LICENSE)), changed to build a **static** FFmpeg on **Apple Silicon Macs** inside
macOS's sandbox: downloads in one phase, the build in a second phase without network access, and
no writes outside the build directory in either. The **non-free and GPL codecs** are always
included (see https://ffmpeg.org/legal.html).

Only what that build uses is here: the script, its `src/` fragments, `patches/`, `sandbox-build`, the two
sandbox profiles, and `homebrew-dep-install.sh` for the prerequisites. The Dockerfiles, CI, web
installers and contributor documentation of the original are not.

## Changes from the original

* `sandbox-build` and the `--fetch-only` / `--offline` phases it runs, with FFmpeg's PGP
  signature always checked in between.
* GPL and non-free codecs always on, with no option to turn them off.
* Apple Silicon only. The Linux, Intel Mac, CUDA, VAAPI, AMF, Intel VPL and OpenCL code is
  removed, and so are `--full-static`, `--update` and the check for new releases of the original.
* The build tools come from Xcode and Homebrew instead of being compiled from source. From
  Homebrew, those are pkg-config (pkgconf) and cmake. nasm, yasm, the autotools, m4, gettext and gperf are not needed. pkg-config and cmake are kept from finding libraries installed by
  Homebrew, and the build fails if `ffmpeg` or `ffprobe` loads any library that is not part of
  macOS.
* OpenSSL is the only TLS library; GnuTLS and `--tls` are removed.
* Only x264, x265, LAME and fdk-aac are built, with zlib and OpenSSL; every other
  library of the original is removed. The build is for MP4 and MKV with H.264 or H.265 video and
  AAC or MP3 audio; FFmpeg's own decoders still read most other formats. See
  [Supported codecs and libraries](#supported-codecs-and-libraries) for what that leaves out.
* FFmpeg 9.1 or newer only; snapshots, `--cleanup`, `--small` and installing from the script
  are removed.
* xHE-AAC encoding with fdk-aac 3.0.
* Fixes for x264 and x265 that no release has yet, in [patches/](patches): 10-bit x264 at
  widths such as 1920 and 720, and x265 with `-preset slow` or slower.
* FFmpeg detects nothing by itself, so that it does not depend on what else is installed on the
  Mac, and everything is compiled with Apple's clang.
* Parallel `make` for the packages that ran it single-threaded.
* No ffplay, and so no SDL: ffplay is the only part of FFmpeg that uses SDL, and FFmpeg does
  not support SDL3 yet. `ffmpeg` and `ffprobe` are unaffected.
* OpenSSL looks for CA certificates in `/etc/ssl`, where macOS keeps them. FFmpeg 9.1 verifies
  certificates by default, and with the original's workspace path every `https://` URL failed.
* `CFLAGS` is no longer exported to the library builds. The original exported it from the
  pkg-config and dav1d steps, which replaced autoconf's default `-O2`, so the libraries built
  after them were not optimized.

## Do not distribute the binaries

You can build FFmpeg with this script and use it yourself. You cannot give the resulting `ffmpeg`,
`ffprobe` or libraries to anyone else, whether or not you charge for them. That includes
publishing them as a download or a GitHub release, and shipping them in a package, a container
image or an app.

The reason is the combination of codecs. x264 and x265 are under the GPL, so the script configures
FFmpeg with `--enable-gpl --enable-version3`, which puts the whole binary under the GPL v3. The
licence of Fraunhofer's fdk-aac is incompatible with the GPL, v2 and v3 alike, so no licence covers
distributing a binary that contains both. FFmpeg only builds them together with
`--enable-nonfree`, which marks the result as unredistributable. `ffmpeg -L` says so too:

```
This version of ffmpeg has nonfree parts compiled in.
Therefore it is not legally redistributable.
```

`--disable=fdk_aac` does not change this: the script always passes `--enable-nonfree`.

If someone else wants this FFmpeg, send them this repository, which is under the MIT licence, and
let them build their own. To distribute FFmpeg, build it without the non-free parts and follow
<https://ffmpeg.org/legal.html>.

## Disclaimer And Data Privacy Notice

This script will download different packages with different licenses from various sources, which may track your usage.
These sources are out of control by the developers of this script.
By downloading and using this script, you are fully aware of this.

---

# Build on macOS

You need a Mac with Apple Silicon. The binaries are built for macOS 27.0 or newer
(`MACOSX_DEPLOYMENT_TARGET` in `src/20-globals.sh`).

### 1. Install the prerequisites

With [Homebrew](https://brew.sh) and Xcode, from the App Store, installed:

```bash
$ ./homebrew-dep-install.sh
```

It downloads Apple's Metal toolchain with `xcodebuild -downloadComponent MetalToolchain`, runs
`brew install gnupg pkgconf cmake`, and imports FFmpeg's
release key `FCF986EA15E6E293A5644F10B4322F04D67658D8` into your gpg keyring. Running it again
only installs what is missing. build-ffmpeg checks for the tools before it starts. Homebrew's `ffmpeg` is not needed, and the build
does not use libraries installed by Homebrew.

Xcode's command line tools alone are not enough. The `yadif_videotoolbox` filter, which
deinterlaces on the GPU, needs the Metal compiler, which works only with Xcode. Without it, the
build stops before it downloads or compiles anything.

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

In both phases nothing outside the build directory is writable. In the build
phase no file in your home folder can be read except this package and the build directory, and
`HOME` points to an empty `home/` in the build directory. The build phase also gets none of your
environment variables except a few harmless ones, such as `PATH` and `NUMJOBS`, so a token
exported in your shell does not reach the code it runs. It cannot use macOS services, which
could make network requests or change your preferences on its behalf, except the one that finds
Apple's Metal compiler, and it cannot type into your terminal. The fetch phase runs nothing from
the build directory, and cannot read `~/.ssh`,
`~/.gnupg`, `~/.aws`, `~/.config/gh`, `~/.netrc` and `~/Library/Keychains`. A build tool installed
inside your home folder (with `pip install --user`, say) cannot run in the build phase, so use
Homebrew's. The profiles
are [sandbox/fetch.sb](sandbox/fetch.sb) and [sandbox/build.sb](sandbox/build.sb). They also
refuse to have a program started through LaunchServices (`open`), Apple Events or launchd,
because macOS would run it outside the sandbox. Before each phase, `sandbox-build` checks
that the profile actually confines writes and that `open` and `launchctl submit` fail inside it.
For the build, it also checks that the network is blocked, that a file in your home folder
cannot be read, and that your preferences and terminal are out of reach.

Between the phases it checks FFmpeg's PGP signature with `gpg` and your keyring, and stops
unless it is a good signature from the FFmpeg release key
`FCF986EA15E6E293A5644F10B4322F04D67658D8`, and that key is neither revoked nor expired. So `gpg` and that key are required. Phase 2 then
builds exactly the tarball fetched in
phase 1: its SHA-256 is recorded then and checked again.

Options other than `--dir=PATH`, `--fetch-only` and `--build-only` go to `build-ffmpeg` in
both phases. Nothing is installed: copy the binaries yourself. The build
directory defaults to `sandbox-work/` and must not contain the script, so the build cannot
change what the next fetch runs.

`--fetch-only` and `--offline` also work on their own, for example to fetch on one machine
and build in an isolated one. Run both with the same options.

### 3. Install

Nothing is installed by the sandboxed build, since that would write outside the build directory.
Copy the binaries yourself, on your own machine only: you
[cannot distribute them](#do-not-distribute-the-binaries). A folder in your home directory needs
no `sudo`:

```bash
$ mkdir -p ~/.local/bin
$ cp sandbox-work/workspace/bin/{ffmpeg,ffprobe} ~/.local/bin/
```

If `~/.local/bin` is not on your `PATH` yet (`sandbox-build` says so at the end), add it and
open a new terminal. This puts it first, so these binaries are used ahead of any other ffmpeg,
such as Homebrew's:

```bash
$ echo 'export PATH="$HOME/.local/bin:$PATH"' >> ~/.zprofile
```

### Logs

`sandbox-work/build.log` has what the build prints on the terminal: one line per step, and the
output of a step that fails. `sandbox-work/logs/` has everything the steps print, warnings
included, in one file per package. To follow a long step:

```bash
$ tail -f sandbox-work/logs/ffmpeg.log
```

A package that is skipped as already built keeps the log of the build it came from.

### Rebuilding

Every package that builds is recorded in `sandbox-work/workspace/done/`, so running
`sandbox-build` again continues where a failed build stopped. A package is rebuilt when its
pinned version or its patches change, when the build directory has moved, or when the minimum macOS
version changes, but not when only its build steps change. After replacing this script
with a newer copy, start the build from scratch and keep the downloads:

```bash
$ rm -rf sandbox-work/workspace
$ ./sandbox-build
```

### Keeping it up to date

FFmpeg needs nothing: every fetch looks up the newest FFmpeg 9.x release on ffmpeg.org, and the
signature check covers it. A new major version (10.x) means changing `FFMPEG_MAJOR_VERSION` in
`src/00-header.sh`, usually together with build steps, so that is left to you.

The libraries are pinned, version and SHA-256, in `src/10-versions.sh`, and bumped by hand from
each project's own releases:

| Library | Where to look for a new version |
| --- | --- |
| zlib | <https://github.com/madler/zlib/releases> |
| OpenSSL | <https://github.com/openssl/openssl/releases> |
| x264 | the newest commit on <https://code.videolan.org/videolan/x264/-/commits/master> |
| x265 | <https://github.com/Multicorewareinc/x265/releases> |
| LAME | <https://sourceforge.net/projects/lame/files/lame/> |
| fdk-aac | <https://sourceforge.net/projects/opencore-amr/files/fdk-aac/> |

To bump one:

1. Get the SHA-256 of the new archive. Use the URL that the library's build function in
   `src/packages/` downloads, with the new version in it.

   ```bash
   $ curl -L --fail -o archive 'URL' && shasum -a 256 archive
   ```

2. In `src/10-versions.sh`, change the version and the SHA-256. If the library has patches in
   `patches/`, delete the ones that the new version includes. The build stops at a patch that no
   longer applies.
3. Run `./sandbox-build`. It rebuilds the packages whose version changed. After a new major
   version of zlib or OpenSSL, which other packages link against, start from scratch instead, as
   in [Rebuilding](#rebuilding).

### Without the sandbox

`./build-ffmpeg --build` runs the same build in one go, with network access, the way the
original script does. It does not install anything either. The build code of the libraries then
runs with all your permissions, and FFmpeg's PGP signature is not checked: only `sandbox-build`
does that.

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
                                 VERSION is a release number, 9.1 or newer, or "latest".
                                 Default: the latest 9.x release, looked up at
                                 https://ffmpeg.org/releases/ at the start of every build.
                                 "latest" here is the newest release of any major version,
                                 not just 9.x. No release is checksum-verified;
                                 the library versions this script builds were chosen and
                                 tested against 9.x.
```

There is no option to rebuild dependencies: a package whose pinned version changed is
rebuilt automatically on the next build.

## Choosing the FFmpeg version

The script tracks a major FFmpeg release line rather than one pinned release: it currently
supports 9.x, set as `FFMPEG_MAJOR_VERSION` in `src/00-header.sh`. Every build starts by
looking up the highest 9.x release listed at <https://ffmpeg.org/releases/> and building
that, so a `9.1.2` released after this script's last update is picked up automatically,
with no script change needed. The version it found is printed before the build starts:

```
Looking up the latest FFmpeg 9.x release on https://ffmpeg.org/releases/ ...
Building FFmpeg 9.1.1, the latest 9.x release.
```

`--ffmpeg-version` overrides that lookup:

```bash
./build-ffmpeg --build --ffmpeg-version=latest   # newest release on ffmpeg.org, any major version
./build-ffmpeg --build --ffmpeg-version=9.1      # a specific release, 9.1 or newer
```

`latest` here is unrestricted - it takes the highest version listed at
<https://ffmpeg.org/releases/> regardless of major version, unlike the default which stays
on 9.x. Releases before 9.1 are refused: the xHE-AAC encoder, which is always built, first appeared
in 9.1.

No FFmpeg release is checksum-verified, pinned default or explicit override alike -
`src/10-versions.sh` carries no checksum for it, since there is no longer one fixed tarball
to describe. The library versions this script pins were picked and tested against 9.x, so
an explicit override to a different major version may not configure or
compile; the script says so before it starts, and a build that fails this way is worth
retrying without `--ffmpeg-version` before reporting it. A release version that does not
exist is rejected up front rather than an hour later, when the FFmpeg download happens.

## Leaving libraries out

`--disable` takes any package name from `--list-packages`, comma-separated or repeated:

```bash
./build-ffmpeg --build --disable=fdk_aac
```

zlib and OpenSSL cannot be disabled — they are marked `always built` in
`--list-packages`.

Names are validated before anything is built, so a typo costs a second rather than an hour.

Environment variables:

| Variable | Effect |
| --- | --- |
| `NUMJOBS=n` | number of parallel jobs (default: all CPU cores) |

---

# Hardware acceleration

### Video Toolbox

[Apple API](https://developer.apple.com/documentation/videotoolbox) to access hardware-accelerated encoders/decoders.
Always available on macOS:

* Encoders and decoders
    * H264 `h264_videotoolbox`
    * H265 `hevc_videotoolbox`
    * ProRes `prores_videotoolbox`
* Filters
    * Deinterlacing `yadif_videotoolbox`, which is why the build needs Apple's Metal compiler

---

# Supported codecs and libraries

* `x264`: H.264 Video Codec (MPEG-4 AVC)
* `x265`: H.265 Video Codec (HEVC)
* `fdk_aac`: Fraunhofer FDK AAC Codec, and its xHE-AAC encoder (`libfdk_xhe_aac`)
* `mp3`: MPEG-1 or MPEG-2 Audio Layer III (LAME)
* `openssl`: TLS for the `https` and `tls` protocols
* `zlib`: compression for PNG, compressed MOV/MP4 headers, Matroska tracks and HTTP

### xHE-AAC

xHE-AAC is a newer kind of AAC, made for low bitrates. Fraunhofer's encoder for it is
`libfdk_xhe_aac`; normal AAC, HE-AAC and HE-AAC v2 are made with `libfdk_aac`.

#### Encoding

Speech in mono, for example a podcast:

```bash
$ ffmpeg -i input.wav -ac 1 -c:a libfdk_xhe_aac -b:a 24k -live_loudness_level -16 speech.m4a
```

Music in stereo:

```bash
$ ffmpeg -i input.wav -c:a libfdk_xhe_aac -b:a 64k -live_loudness_level -16 music.m4a
```

With a variable bitrate, from `-vbr 0`, the smallest, to `-vbr 6`:

```bash
$ ffmpeg -i input.wav -c:a libfdk_xhe_aac -vbr 2 -live_loudness_level -16 music.m4a
```

The sound of a video, with the picture left as it is. MKV works as well:

```bash
$ ffmpeg -i input.mp4 -c:v copy -c:a libfdk_xhe_aac -b:a 64k -live_loudness_level -16 output.mp4
```

For HTTP Live Streaming. A player can start or switch only at an access point, and
`-rap_interval` puts one at least every 2 seconds instead of every 5:

```bash
$ ffmpeg -i input.wav -c:a libfdk_xhe_aac -b:a 48k -live_loudness_level -16 -rap_interval 2 \
    -f hls -hls_time 6 -hls_segment_type fmp4 -hls_playlist_type vod audio.m3u8
```

What to know about the encoder:

* **It always changes the loudness**, towards a target that you set with `-live_loudness_level`,
  from -31 to -10 LUFS. The default is -24, which is quiet: -16 is common for podcasts and
  streaming. The difference between quiet and loud passages can change as well. This cannot be
  turned off. Where it matters, use `libfdk_aac`, which leaves the level alone.
* It takes mono and stereo at 44.1 or 48 kHz. FFmpeg converts anything else, and mixes surround
  sound down to stereo.
* The bitrate is rounded down to a multiple of 2 kbit/s. In tests, mono worked from 12 kbit/s, and
  stereo from 16 to 320 kbit/s.

#### Decoding

**Always put `-c:a aac_at` before `-i` for xHE-AAC**, to use macOS's decoder. FFmpeg's own, which is
the default, does not support all of xHE-AAC, and `ffmpeg` can still finish as if nothing had
happened. In tests, stereo of 48 and 64 kbit/s lost a channel, and files of 80 kbit/s and more
lost up to a quarter of their length.

To see whether a file is xHE-AAC:

```bash
$ ffprobe -v error -select_streams a:0 -show_entries stream=profile -of csv=p=0 input.m4a
xHE-AAC
```

To convert it to WAV, normal AAC or MP3:

```bash
$ ffmpeg -c:a aac_at -i input.m4a output.wav
$ ffmpeg -c:a aac_at -i input.m4a -c:a libfdk_aac -b:a 128k output.m4a
$ ffmpeg -c:a aac_at -i input.m4a -c:a libmp3lame -q:a 2 output.mp3
```

Fraunhofer's decoder is right too. Without `-drc_level -2`, it turns everything down to about
-24 LUFS:

```bash
$ ffmpeg -c:a libfdk_aac -drc_level -2 -i input.m4a output.wav
```

Copying needs no decoder:

```bash
$ ffmpeg -i input.m4a -c copy output.mkv
```

Use `aac_at` for xHE-AAC only. It outputs HE-AAC at half the sample rate, and HE-AAC v2 in mono,
which FFmpeg's own decoder gets right.

### What is not covered

Everything else comes from FFmpeg itself. Among what that does not cover:

* No AV1 decoding in software. FFmpeg's own AV1 decoder needs Video Toolbox, on M3 or newer.
* No AV1, VP8 or VP9 encoding, and Opus and Vorbis only with FFmpeg's experimental encoders.
  All four still decode.
* No `subtitles`, `ass` or `drawtext` filter. Subtitle streams are still read, converted and
  muxed.
* No DASH (`.mpd`) or IMF input, and no Blu-ray input.
* No WebP encoding, and no JPEG XL.
* No `zscale` filter, which many recipes for converting HDR to SDR use. `tonemap` is there.
* No bzip2-compressed Matroska tracks and no LZMA-compressed TIFF: bzlib and lzma are
  disabled, so FFmpeg does not link the copies macOS or Homebrew provide.

---
