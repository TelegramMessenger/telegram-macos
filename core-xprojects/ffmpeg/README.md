# FFmpeg on Linux and Windows

`packages/MediaDecodeXPC` reads films and sounds with FFmpeg in a confined process on every system. The Mac builds it with `ffmpeg/build.sh` in Xcode. On Linux and Windows a script builds it with dav1d, libvpx, OpenH264 and Opus. The version, the sources and the lists of decoders, demuxers and parsers are read from `ffmpeg/build.sh`, so a format that is added for the Mac is there too. What Apple's libraries decode on the Mac, FFmpeg decodes itself. OpenH264 and FFmpeg's `aac` are there to encode: the decoder of H.264 is FFmpeg's own.

The package looks for the result in `core-xprojects/ffmpeg/build/<arch>`. Without it only the side of the app is built. SwiftPM keeps what it found, so pass `--manifest-cache none` once after you build or remove it.

**Linux:** see [Only FFmpeg](../calls/README.md#only-ffmpeg).

**Windows** on x64 or ARM64 needs, all for the machine's own processor:

- Swift, for its clang,
- the Visual Studio Build Tools with the C++ tools,
- Git for Windows,
- `make`, `ninja` and `meson` on `PATH`, and `nasm` on x64,
- `submodules/telegram-ios` with its folders `submodules/ffmpeg` and `third-party/opus`.

```sh
python core-xprojects/ffmpeg/ffmpeg_windows.py core-xprojects/ffmpeg/build/x64
swift test --manifest-cache none --package-path packages/MediaDecodeXPC -Xcxx -D_ALLOW_COMPILER_AND_STL_VERSION_MISMATCH
```

On ARM64 the folder is `build/arm64`. `--msvc-version` chooses an older Visual Studio toolset there, as for [the call library](../calls/README.md#windows).

The logs and the sources are in the `build` of the folder, which you can delete after a build has saved its licences. Keep `include`, `lib`, `licenses` and the build stamp. On Linux, keep `HEADERS` alongside them so the build can tell whether all the published headers are still there. An older cache without `licenses` still needs the build's own source tree for packaging. [When it is built again](../calls/README.md#built-once).

On Windows the graphics card decodes H.264, HEVC and AV1 from 1280 × 720 on through Direct3D 11. Without a card that can do it, or when it fails, the processor goes on.

libvpx reads VP9 with 10 and 12 bits here, as the library of the Linux distributions does. The one of the Mac doesn't.
