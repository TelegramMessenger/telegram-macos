# Calls on Linux and Windows

`calls.py` builds WebRTC (`submodules/tg_owt`) and tgcalls (`submodules/tgcalls`) for Linux x64 and arm64 as static libraries, without the Objective-C wrapper and Apple frameworks. From them it links `libcall_engine.so`, the one library the app needs, and `libcall_media.so`, which only the helpers `CallAudioService` and `CallVideoService` load to decode what the other side of a call sends. At the end it runs three programs: [probe.cpp](probe.cpp) is linked with every object of the two libraries and creates and destroys an instance of each call version, [engine_probe.cpp](engine_probe.cpp) connects two calls through `libcall_engine.so` and quits at 300 moments of a call, and [group_probe.cpp](group_probe.cpp) runs the group call tests of the Mac: members of group and conference calls talk through a small media server in the same process.

`calls_windows.py` does the same on Windows x64 and ARM64 and makes `call_engine.dll` and `call_media.dll` with their import libraries, see [Windows](#windows).

## Build

On Ubuntu 24.04:

```sh
apt-get update
apt-get install -y --no-install-recommends ca-certificates git python3 clang-18 lld-18 llvm-18 cmake ninja-build meson nasm gperf make perl pkg-config \
    libasound2-dev libpulse-dev libpipewire-0.3-dev libglib2.0-dev libgbm-dev libdrm-dev libegl-dev libgl-dev zlib1g-dev \
    libx11-dev libxcomposite-dev libxdamage-dev libxext-dev libxfixes-dev libxrandr-dev libxtst-dev
git submodule update --init -- submodules/tg_owt submodules/tgcalls submodules/telegram-ios
git -C submodules/telegram-ios submodule update --init -- third-party/td/td
python3 -B core-xprojects/calls/calls.py <folder>
```

A public checkout gets the submodules with these commands instead. They need no SSH key, and `git clone` and `sparse-checkout` aren't needed where `submodules/telegram-ios` is there already for `tools/engine/stage.py`:

```sh
git config submodule.submodules/tg_owt.url https://github.com/macosswift/tg_owt.git
git config submodule.submodules/tgcalls.url https://github.com/TelegramMessenger/tgcalls.git
git submodule update --init -- submodules/tg_owt submodules/tgcalls
git clone --filter=blob:none --sparse --single-branch --branch loom-macos-pin https://github.com/TelegramMessenger/Telegram-iOS.git submodules/telegram-ios
git -C submodules/telegram-ios sparse-checkout set submodules/ffmpeg third-party/mozjpeg third-party/opus third-party/rnnoise third-party/td
git -C submodules/telegram-ios submodule update --init -- third-party/td/td
```

`--arch arm64` builds for arm64 on an x64 machine and runs the test program in QEMU. It needs `qemu-user-static` and the arm64 packages beside the x64 ones:

```sh
dpkg --add-architecture arm64
sed -i 's/^Types: deb$/&\nArchitectures: amd64/' /etc/apt/sources.list.d/ubuntu.sources
cat > /etc/apt/sources.list.d/arm64.sources <<END
Types: deb
Architectures: arm64
URIs: http://ports.ubuntu.com/ubuntu-ports
Suites: noble noble-updates noble-security
Components: main universe
Signed-By: /usr/share/keyrings/ubuntu-archive-keyring.gpg
END
apt-get update
apt-get install -y --no-install-recommends qemu-user-static $(for name in libstdc++-13-dev libasound2-dev libpulse-dev \
    libpipewire-0.3-dev libglib2.0-dev libgbm-dev libdrm-dev libegl-dev libgl-dev zlib1g-dev libx11-dev libxcomposite-dev libxdamage-dev \
    libxext-dev libxfixes-dev libxrandr-dev libxtst-dev; do echo $name:arm64; done)
```

## Result

| Path below `<folder>/<arch>` | What it is |
|---|---|
| `lib` | `libcall_engine.so`, which holds everything below it and exports only the functions of [call_engine.h](../../packages/TelegramCallsCore/Sources/CCallEngine/include/call_engine.h), `libcall_media.so`, the decoders for sound and pictures in the helpers `CallAudioService` and `CallVideoService` ([call_media.h](../../packages/CallsMediaIsolation/Sources/CCallMedia/include/call_media.h)), `libcall_parts.so`, the FFmpeg reader of broadcast parts ([call_parts.h](../../packages/CallsMediaIsolation/Sources/CCallParts/include/call_parts.h)), which nothing loads, because the helper `CallPartsService` is linked with FFmpeg itself, and `libtgcalls.a`, `libtg_owt.a` and the libraries they need |
| `SHA256SUMS` | The checksums of `lib` |
| `sources`, `include` | The headers the libraries were built with: `sources` has the submodules with `calls.patch` applied |
| `build` | Work files and a log for every library. `include` links to the headers in it |

`packages/TelegramCallsCore` links `call_engine` from here. With the engine of [`tools/engine`](../../tools/engine/README.md) and its Rust library this runs the tests that connect calls, without a sound device:

```sh
TELEGRAM_ENGINE=<engine folder> CLIENT_CALLS_LIBRARY=<folder>/<arch>/lib swift test --package-path packages/TelegramCallsCore
```

The target `probe` in [CMakeLists.txt](CMakeLists.txt) shows what a program needs: the definitions and include folders of `tg_owt` and the order of the libraries.

The same inputs give the same files, so `<folder>/<arch>` can be kept, moved and used again for the same submodule commits, everything in `core-xprojects`, `packages/TelegramCallsCore/Sources/CCallEngine`, `packages/CallsMediaIsolation` and Ubuntu packages. Of the caller's environment only `HOME`, `PATH` and `TMPDIR` reach the build, the date is fixed, and paths of the machine are mapped or stripped.

## Built once

Run the scripts as often as you like: a library is only built again when something it is made from changed. Each finished folder has a file `stamp` with a digest of the sources (also of changes that aren't committed), the scripts, the patches, the options and the architecture. [`stamp.py`](../stamp.py) compares it in under a second.

- After a change the folder is removed and built again. When only `packages/TelegramCallsCore/Sources/CCallEngine` or the C++ of `packages/CallsMediaIsolation` changed, just that is compiled and linked.
- A build that stops leaves no `stamp` and starts anew the next time.
- A folder without a `stamp`, from before there were stamps, stays and the script says so. Remove it to build it again.
- Compilers and system packages aren't part of the digest, nor is `--msvc-version`. Remove the folder after changing them.

`packages/TelegramHost/build.py` does the same for the Rust libraries `loom-media`, `speech-native`, `tinyasr` and `tlottie`.

## Windows

You need:

- Visual Studio 2022 or its Build Tools with the C++ tools and a Windows SDK. The script finds them by itself, no developer prompt is needed.
- Swift for Windows. Its clang compiles everything except tde2e, and its SDK has the zlib that is linked in.
- Git for Windows. Its `perl` and `sh` run the configure scripts.
- CMake, Ninja, Meson and GNU Make on the `PATH`. NASM is only needed for x64.
- For ARM64, use native Windows, Python and Swift for ARM64, and the ARM64 C++ tools from Visual Studio. The build runs the native test programs, not an x64 executable under emulation.

After the same submodule commands:

```powershell
python -B core-xprojects/calls/calls_windows.py <folder>
$env:PATH = "<folder>\x64\lib;$env:PATH"
```

For ARM64, install GNU Make in MSYS2. On `PATH`, put Git for Windows' `cmd` before MSYS2's `usr/bin`, followed by Git's `usr/bin` and `bin`. Check with `where.exe` that `git` and `perl` resolve to Git for Windows, but both `sh` and `make` resolve to the same MSYS2 installation. This is needed by libvpx's recursive Make build.

For Windows ARM64 instead, use:

```powershell
python -B core-xprojects/calls/calls_windows.py <folder> --arch arm64
```

The output is `<folder>/arm64/lib`; the original command still builds x64.

If the latest Visual Studio toolset needs a newer clang than Swift provides, use a compatible installed ARM64 toolset. For example, Swift 6.4.4 uses clang 21, while Visual Studio 2026's MSVC 14.52 headers require clang 22. Install the Visual Studio 2022 v143 ARM64 C++ tools (14.44) and select them with `--arch arm64 --msvc-version 14.44`. This passes the requested toolset version to Visual Studio, not a compiler-version-check override. The script stops if that ARM64 toolset is unavailable or a different compiler was selected. The x64 command is unchanged.

On a standard Windows 11 ARM64 runner with Swift 6.4.4 and MSVC 14.44.35207, `--arch arm64 --msvc-version 14.44.35207 --jobs 3` built all eight libraries, both DLLs and ran the three native probes in 16 minutes 12 seconds.

Keep `<folder>` short, such as `C:\calls`: the paths of some sources are long.

`lib` has `call_engine.dll`, `call_media.dll` and `call_parts.dll` with their import libraries, and the static libraries. Nothing loads `call_parts.dll`: `CallPartsService` is linked with FFmpeg itself. `include` has copies of the headers, because links need a privilege on Windows. The script reads the export tables of all three and stops when one has a name without its prefix or a path of this machine. Then it runs the same three programs as on Linux. Windows has no `fork`, so `engine_probe.exe` starts itself again for each of the 300 moments.

What differs from Linux:

- [windows.cmake](windows.cmake) has the parts of WebRTC for Windows and [linux.cmake](linux.cmake) those for Linux. Everything else in [CMakeLists.txt](CMakeLists.txt) is shared.
- All libraries use the Visual C++ runtime as DLLs, which [tools/package-app](../../tools/package-app/README.md) puts beside the program anyway.
- tde2e is built by the Visual Studio compiler, because TDLib doesn't know `clang-cl`. Its generator needs no gperf here.
- OpenSSL is built with `nmake`, which has no parallel jobs. The script starts several for separate objects.
- The perl of Git has no `Locale::Maketext::Simple`, `ExtUtils::MakeMaker` and `Pod::Usage`. `windows/perl` has the few functions of them that OpenSSL's configure script calls. `windows/pkg-config` answers FFmpeg's question about Opus, and `windows/zlib.h` declares the functions of the zlib in the Swift SDK, which comes without a header.
- Sound goes through WASAPI, cameras through DirectShow and screens through DXGI and GDI. WebRTC's capture through Windows.Graphics.Capture is left out: it needs a newer SDK than 10.0.22621.
- ARM64 uses the native ARM64 Visual Studio environment, Swift SDK zlib, ARM64 OpenSSL/libvpx/FFmpeg targets and Opus NEON without its ARM32 runtime detection. Only an explicit ARM64 build checks that the C and C++ compilers both target native ARM64 before selecting the NEON sources. The script checks the PE architecture of the three DLLs and each probe before running the native probes.
- Two builds work the same but don't give the same bytes.

With 11 jobs on a laptop that was also doing other work, OpenSSL, the codecs, mozjpeg and tde2e took 13 minutes and everything 28.

## Only FFmpeg

`packages/MediaDecodeXPC` decodes films and sounds with FFmpeg in a confined process, on the Mac and on Linux. `packages/CallsMediaIsolation` reads broadcast parts with it. `--ffmpeg` builds only FFmpeg and the codecs it uses, in about a minute. It needs only `submodules/telegram-ios` and fewer packages:

```sh
apt-get install -y --no-install-recommends python3 clang-18 lld-18 llvm-18 make meson nasm ninja-build perl zlib1g-dev
```

```sh
python3 -B core-xprojects/calls/calls.py core-xprojects/ffmpeg/build --ffmpeg
swift test --manifest-cache none --package-path packages/MediaDecodeXPC
```

Cross-building with `--ffmpeg --arch arm64` still needs the ARM64 development packages, and runs without QEMU.

The two packages look for it in `core-xprojects/ffmpeg/build/<arch>`. Without it they have only the side of the app. SwiftPM keeps what it found, so pass `--manifest-cache none` once after building or removing it.

The version, decoders, demuxers, parsers and muxers come from `core-xprojects/ffmpeg/ffmpeg/build.sh`, the build for the Mac: a format that is added there is also added here. What Apple's libraries do there, FFmpeg does itself here: ALAC, MS GSM and the AAC encoder. The H.264 encoder is OpenH264, and libvpx also reads VP9 with 10 and 12 bits. Never enable x264 or x265: their licence is not compatible with FFmpeg's LGPL build.

## Only Opus

The voice recorder in `packages/MediaRecorder` needs only Opus from this list. `opus.py` builds it alone, from the same archive, on Linux, macOS and Windows. Windows needs CMake, Ninja and `clang-cl` in a developer prompt, the others a C compiler and `make`:

```sh
python3 -B core-xprojects/calls/opus.py <folder>
LOOM_PORTABLE=1 VOICE_OPUS_LIBRARY=<folder> swift test --package-path packages/MediaRecorder
```

`<folder>` is an absolute path. `<folder>/<arch>` of `calls.py` works too. With it the package has the product `OpusPackets`, whose `LibOpus` is the codec for `OggOpusVoiceCodec`. With `TELEGRAM_ENGINE` as well, `MediaRecorder` on Linux and Windows records voice messages with it. Without it the package builds as before, and a recording says that it failed. It is for the recordings the app makes itself: voice messages from other people are read by the sandboxed player.

## Build time

With 32 jobs for each architecture, both at the same time, on an AMD Threadripper 3970X with 64 threads that was more or less busy with other builds:

| Part | Minutes |
|---|---|
| OpenSSL, the codecs, mozjpeg | 4 to 7 |
| WebRTC, tgcalls and the test program | 4 to 9 |
| Everything | 8 to 16 |

## Versions and flags

| Library | Version | Sources | Built with |
|---|---|---|---|
| WebRTC | M159 | `submodules/tg_owt` | The source lists and definitions of its own `CMakeLists.txt`, with `WEBRTC_LINUX` for `WEBRTC_MAC` and the Linux parts for sound, cameras and screens |
| tgcalls | pinned commit | `submodules/tgcalls` | The files of the package for macOS, with `platform/tdesktop` for `platform/darwin` |
| OpenSSL | 3.5.10 | `core-xprojects/openssl` | Libraries only, without modules, and it never reads a configuration file |
| Opus | 1.6.1 | `submodules/telegram-ios` | DRED, with weights that the program hands over |
| libvpx | 1.17.0 | `core-xprojects/libvpx` | VP8 and VP9, on Linux also with 10 and 12 bits |
| OpenH264 | 2.7.0 | `core-xprojects/OpenH264` | The encoder and decoder for H.264 |
| dav1d | 1.5.5 | `core-xprojects/dav1d` | The decoder for AV1 |
| FFmpeg | 8.1.4 | `submodules/telegram-ios` | On Linux the formats of the build for macOS, see [Only FFmpeg](#only-ffmpeg). On Windows only the decoders for H.264 and Opus and the readers for MP4 and Ogg, for group call broadcasts |
| mozjpeg | 4.1.5 | `submodules/telegram-ios` | For cameras that send JPEG |
| tde2e | pinned commit | `submodules/telegram-ios` | The encryption of conference calls, from TDLib |
| RNNoise | pinned commit | `submodules/telegram-ios` | Its functions get the prefix `rnnoise_`, because Opus has the same names |

The versions and checksums of OpenSSL, Opus and FFmpeg are read from the build scripts in `core-xprojects`, so macOS and Linux always have the same ones. The engine in `tools/engine` has no OpenSSL of its own: its cryptography is Rust.

Everything is compiled by clang 18 in release mode against libstdc++, which the app links too. `RECIPES` in `calls.py` has the flags of every library.

`calls.patch` changes a few lines in eleven files of WebRTC:

- `payload_type_picker.cc`, `rtp_config.cc`, `ssl_stream_adapter.h` and the two files of `echo_detector` use what only libc++ allows. WebRTC is built with libc++ upstream.
- `pipewire_session.cc` calls `spa_pod_type_size`, which the PipeWire 1.0 of Ubuntu 24.04 doesn't have.
- `video_capture_impl.cc` brings the frame of a camera that sends JPEG to limited range (16 to 235). JPEG has the full range, the other formats don't, and nothing marks the frame.
- `audio_device_pulse_linux.cc` and its two headers give the sound devices of PulseAudio an id, `hw:` with the numbers of the sound card and of the device, take the request for the default device, which WebRTC refuses there, and keep the name of the chosen device instead of its place in the list, which changes when another device is unplugged. While the chosen device is gone, a stream that starts uses the default one.
- `crypto_openssl11.cpp` calls `FIPS_mode`, which OpenSSL 3 doesn't have. The build for macOS makes the same change.

In six files of tgcalls it switches on what the Mac has: the sound decoders of every kind of call and all picture decoders go through `packages/CallsMediaIsolation`, so that what the other side sends is decoded in a helper process. `probe` and `group_probe` decode in their own process with `call_engine_decode_here()`. Before that, `group_probe` checks that both group engines hand every sound decoder over: nobody answers, and no voice is heard. `engine_probe` quits in the middle of such calls, as the app does.

In `GroupInstanceReferenceImpl.cpp` it also gives every layer of a camera in a group call half the width and height of the layer above it. WebRTC sets a scale of 1 on the first one, and all three went out at full size. `probe` sends a camera of 1280 by 720 through both group engines and reads the smallest picture back: 320 by 180.

## Sound, cameras and screens

- tgcalls has no sound device of its own on Linux. `systemAudio` in `call_engine.cpp` hands it PulseAudio (also the PulseAudio server of PipeWire), or ALSA when that doesn't start, or a silent device when the machine has no sound. It has to be one that starts: otherwise WebRTC tries PulseAudio once more by itself and ends the process.
- The app names a sound device by its card in `/proc/asound`, `hw:CARD=PCH,DEV=0`. `soundID` in `call_sound.h` turns that into the id from `calls.patch`. A device without a sound card, for example a Bluetooth headset, has no id and is used only as the system's default. With ALSA alone a call always uses the default devices.
- WebRTC's threads keep running after a call, and a program that exits while they work can crash in OpenSSL or tgcalls. Call `call_engine_prepare_to_quit` before `exit`; no call works after it.
- A microphone has a mute switch of its own (`IAudioEndpointVolume` on Windows), which counts for the whole computer and stays as it is after a call. The group engines would use it for muting. `SharedMicrophone` in `call_microphone.h` stands in front of the sound device of every system and tells them that there is none, so muting only stops the sending.
- `VideoCaptureInterface` opens cameras through V4L2. WebRTC can also open cameras through the portal, tgcalls doesn't ask for it yet. The app names a camera by its place in `/sys/devices`, `engineCamera` in `call_video.cpp` turns that into the name WebRTC uses. On Windows it does the same for the app's names there: a device link up to `#{`, or the registry key of a virtual camera without a link.
- `call_engine_copy_plane` gives every frame in full range, which the app draws: `Video` in `call_video.cpp` stretches it, unless its `color_space()` says that it is full already.
- Screens depend on the session. Under Wayland the app shares `desktop_capturer_pipewire`: the desktop portal asks which screen or window, and without the portal nothing can be shared. In an X11 session WebRTC's X11 capturers take what the app names: `desktop_capturer_screen_<atom of the RandR monitor>` or `desktop_capturer_window_<X window>`. There `desktop_capturer_pipewire` takes all screens as one picture, without asking. The sound devices are built without X11: with it WebRTC reads the whole keyboard to detect typing.
- ALSA, PulseAudio, PipeWire and the X11 libraries are loaded when they are used, so the app also starts on a machine without them. [x11.sigs](x11.sigs) lists the X functions; `calls.py` writes a stand-in for each of them, and `XOpenDisplay` answers that there is no display when a library or a function is missing. A window can close while WebRTC reads it, and Xlib's own error handler then ends the process, so the first `XOpenDisplay` replaces that handler with one that ignores the error. A handler that the program set itself stays. GLib, GBM, DRM and zlib are linked dynamically.
