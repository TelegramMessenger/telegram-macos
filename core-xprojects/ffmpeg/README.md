# FFmpeg on Windows

`ffmpeg_windows.py` builds the libraries that `packages/MediaDecodeXPC` decodes films and sounds with: FFmpeg, dav1d, libvpx and Opus. The versions, the sources and the lists of decoders, demuxers and parsers are the ones of the Mac, read from `ffmpeg/build.sh`. Decoders of Apple are replaced by FFmpeg's own.

You need Windows on x64 with:

- Swift, for its clang,
- the Visual Studio Build Tools with the C++ tools,
- Git for Windows,
- `make`, `nasm`, `ninja` and `meson` on `PATH`,
- `submodules/telegram-ios` with its folders `submodules/ffmpeg` and `third-party/opus`.

```sh
python core-xprojects/ffmpeg/ffmpeg_windows.py C:/ffmpeg
```

The folder must not exist. The libraries are in `lib` and the headers in `include` afterwards. The logs and the sources are in `build`, which you can delete.

Then build the helper and run its tests:

```powershell
$env:MEDIA_DECODE_FFMPEG = "C:/ffmpeg"
swift test --package-path packages/MediaDecodeXPC --filter MediaDecodeSessionTests -Xcxx -D_ALLOW_COMPILER_AND_STL_VERSION_MISMATCH
```

libvpx reads VP9 with 10 and 12 bits here, as the library of the Linux distributions does. The one of the Mac doesn't.
