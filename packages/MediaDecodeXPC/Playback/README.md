# Media player for Linux and Windows

On the Mac, `MediaDecodeServer` reads films, sounds and stickers in an XPC service. On Linux and Windows this crate does it in `MediaPlaybackHelper`, a separate process that `PlatformIsolation` starts without network and files. The Mac app doesn't build, link or ship any of it.

| Part | What it does |
|---|---|
| `Playback/` | Decodes TGS, GIF, WebM (VP9 with alpha), MP4 (H.264 with AAC, ALAC, FLAC, MP3 or Opus sound), Ogg Opus and MP3 |
| `Playback/h264` | Compiles the H.264 decoder from `core-xprojects/OpenH264/source` |
| `Playback/vp9` | Compiles the VP9 decoder of the libvpx that Telegram-iOS pins, with its NEON, SSE2, SSSE3 and AVX2 C code selected for the processor at run time, and without its assembly and threads |
| `Sources/MediaPlayback` | `PlaybackSession` serves byte ranges of one file to the helper and receives frames and samples. A video comes as I420 planes with its colour matrix and the way it was filmed, the rest as RGBA. `VideoProbe` checks a video that is sent |
| `Sources/MediaPlaybackHelper` | The program of the helper |
| `Sources/MediaPlaybackNative` | The C functions of the crate |

`MediaDecodeService`, the program behind `MediaDecodeClient`, plays H.264 films with this crate too, where it is built without FFmpeg. That is always so on Windows. `src/films.rs` gives it whole pictures with the times, the matrix, the pixel shape and the colours of the file, as FFmpeg does. `PlaybackMediaDecoder` in `MediaDecodeServer` calls it, `FFmpegMediaDecoder` beside it calls FFmpeg, and both share `PortableMediaStream`. Sound and other formats are refused for now.

`Platform.current.mediaFiles` asks the same helper about a song or a video that is sent: its tags, length and size, its cover, or its first frame. `IsolatedMediaFiles` in `PlatformServices` gives it the parts of the file that it asks for, and `src/files.rs` answers.

## Build and test

```sh
git submodule update --init -- submodules/telegram-ios
git -C submodules/telegram-ios submodule update --init -- third-party/libvpx/libvpx
cd packages/MediaDecodeXPC
cargo test --release --locked --manifest-path Playback/Cargo.toml
cargo build --release --locked --lib --manifest-path Playback/Cargo.toml
MEDIA_PLAYBACK_LIBRARY=$PWD/Playback/target/release swift test --filter MediaPlaybackTests
MEDIA_PLAYBACK_LIBRARY=$PWD/Playback/target/release swift test --filter MediaDecodeFilmTests
```

Without `MEDIA_PLAYBACK_LIBRARY` the package has only the side of the app, `MediaPlayback`, and its tests. On x86-64 the build needs `nasm` on `PATH`, on a Mac with an Intel processor from `brew install nasm`, and stops without it: the fast code of the H.264 decoder is written for that assembler. ARM64 doesn't need it.
