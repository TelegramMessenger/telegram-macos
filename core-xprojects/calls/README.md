# Calls on Linux

`calls.py` builds WebRTC (`submodules/tg_owt`) and tgcalls (`submodules/tgcalls`) for Linux x64 and arm64 as static libraries, without the Objective-C wrapper and Apple frameworks. From them it links `libcall_engine.so`, the one library the app needs. At the end it runs three programs: [probe.cpp](probe.cpp) is linked with every object of the two libraries and creates and destroys an instance of each call version, [engine_probe.cpp](engine_probe.cpp) connects two calls through `libcall_engine.so` and quits at 300 moments of a call, and [group_probe.cpp](group_probe.cpp) runs the group call tests of the Mac: members of group and conference calls talk through a small media server in the same process.

## Build

On Ubuntu 24.04:

```sh
apt-get update
apt-get install -y --no-install-recommends ca-certificates git python3 clang-18 lld-18 llvm-18 cmake ninja-build meson nasm gperf make perl pkg-config \
    libasound2-dev libpulse-dev libpipewire-0.3-dev libglib2.0-dev libgbm-dev libdrm-dev libegl-dev libgl-dev zlib1g-dev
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
    libpipewire-0.3-dev libglib2.0-dev libgbm-dev libdrm-dev libegl-dev libgl-dev zlib1g-dev; do echo $name:arm64; done)
```

## Result

| Path below `<folder>/<arch>` | What it is |
|---|---|
| `lib` | `libcall_engine.so`, which holds everything below it and exports only the functions of [call_engine.h](../../packages/TelegramCallsCore/Sources/CCallEngine/include/call_engine.h), `libcall_parts.so`, the FFmpeg reader of broadcast parts that only the helper `CallPartsService` loads ([call_parts.h](../../packages/CallsMediaIsolation/Sources/CCallParts/include/call_parts.h)), and `libtgcalls.a`, `libtg_owt.a` and the libraries they need |
| `SHA256SUMS` | The checksums of `lib` |
| `sources`, `include` | The headers the libraries were built with: `sources` has the submodules with `calls.patch` applied |
| `build` | Work files and a log for every library. `include` links to the headers in it |

`packages/TelegramCallsCore` links `call_engine` from here. With the engine of [`tools/engine`](../../tools/engine/README.md) and its Rust library this runs the tests that connect calls, without a sound device:

```sh
TELEGRAM_ENGINE=<engine folder> CLIENT_CALLS_LIBRARY=<folder>/<arch>/lib swift test --package-path packages/TelegramCallsCore
```

The target `probe` in [CMakeLists.txt](CMakeLists.txt) shows what a program needs: the definitions and include folders of `tg_owt` and the order of the libraries.

The same inputs give the same files, so `<folder>/<arch>` can be kept, moved and used again for the same submodule commits, everything in `core-xprojects`, `packages/TelegramCallsCore/Sources/CCallEngine`, `packages/CallsMediaIsolation/Sources/CCallParts` and Ubuntu packages. Of the caller's environment only `HOME`, `PATH` and `TMPDIR` reach the build, the date is fixed, and paths of the machine are mapped or stripped.

## Only Opus

The voice recorder in `packages/MediaRecorder` needs only Opus from this list. `opus.py` builds it alone, from the same archive, on Linux, macOS and Windows. Windows needs CMake, Ninja and `clang-cl` in a developer prompt, the others a C compiler and `make`:

```sh
python3 -B core-xprojects/calls/opus.py <folder>
LOOM_PORTABLE=1 VOICE_OPUS_LIBRARY=<folder> swift test --package-path packages/MediaRecorder
```

`<folder>` is an absolute path. `<folder>/<arch>` of `calls.py` works too. With it the package has the product `OpusPackets`, whose `LibOpus` is the codec for `OggOpusVoiceCodec`. Without it the package builds as before. It is for the recordings the app makes itself: voice messages from other people are read by the sandboxed player.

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
| libvpx | 1.17.0 | `core-xprojects/libvpx` | VP8 and VP9 |
| OpenH264 | 2.7.0 | `core-xprojects/OpenH264` | The encoder and decoder for H.264 |
| dav1d | 1.5.5 | `core-xprojects/dav1d` | The decoder for AV1 |
| FFmpeg | 8.1.4 | `submodules/telegram-ios` | The decoders for H.264 and Opus (through libopus), and the readers for MP4 and Ogg, for group call broadcasts |
| mozjpeg | 4.1.5 | `submodules/telegram-ios` | For cameras that send JPEG |
| tde2e | pinned commit | `submodules/telegram-ios` | The encryption of conference calls, from TDLib |
| RNNoise | pinned commit | `submodules/telegram-ios` | Its functions get the prefix `rnnoise_`, because Opus has the same names |

The versions and checksums of OpenSSL, Opus and FFmpeg are read from the build scripts in `core-xprojects`, so macOS and Linux always have the same ones. The engine in `tools/engine` has no OpenSSL of its own: its cryptography is Rust.

Everything is compiled by clang 18 in release mode against libstdc++, which the app links too. `RECIPES` in `calls.py` has the flags of every library.

`calls.patch` changes twelve lines in seven files of WebRTC:

- `payload_type_picker.cc`, `rtp_config.cc`, `ssl_stream_adapter.h` and the two files of `echo_detector` use what only libc++ allows. WebRTC is built with libc++ upstream.
- `pipewire_session.cc` calls `spa_pod_type_size`, which the PipeWire 1.0 of Ubuntu 24.04 doesn't have.
- `crypto_openssl11.cpp` calls `FIPS_mode`, which OpenSSL 3 doesn't have. The build for macOS makes the same change.

## Sound, cameras and screens

- tgcalls has no sound device of its own on Linux. `systemAudio` in `call_engine.cpp` hands it PulseAudio (also the PulseAudio server of PipeWire), or ALSA when that doesn't start, or a silent device when the machine has no sound. It has to be one that starts: otherwise WebRTC tries PulseAudio once more by itself and ends the process.
- WebRTC names sound devices on Linux but gives them no ids, so a call always uses the system's default microphone and speakers.
- WebRTC's threads keep running after a call, and a program that exits while they work can crash in OpenSSL or tgcalls. Call `call_engine_prepare_to_quit` before `exit`; no call works after it.
- `VideoCaptureInterface` opens cameras through V4L2 and screens through the desktop portal and PipeWire. WebRTC can also open cameras through the portal, tgcalls doesn't ask for it yet. The app names a camera by its place in `/sys/devices`, `engineCamera` in `call_video.cpp` turns that into the name WebRTC uses. The app shares a screen as `desktop_capturer_pipewire`: the desktop asks which one, and a session without the portal can't share.
- ALSA, PulseAudio and PipeWire are loaded when they are used, so the app also starts on a machine without them. GLib, GBM, DRM and zlib are linked dynamically.
