# Media decoder in Rust

A static library that decodes TGS, GIF, WebM (VP9 with alpha), MP4 (H.264 with AAC, ALAC, FLAC, MP3 or Opus sound), Ogg Opus and MP3 on Linux, Windows and macOS. It is made for a sandboxed helper process: `client_playback_answer` takes one request as bytes and `client_playback_take` gives its reply, and it opens no file itself.

- `vp9` compiles the VP9 decoder of the libvpx that Telegram-iOS pins, with its NEON, SSE2, SSSE3 and AVX2 C code selected for the processor at run time, and without its assembly and threads.
- `h264` compiles the H.264 decoder from `core-xprojects/OpenH264/source`. Its fast code for x86-64 needs `nasm` on `PATH`, and the build stops without it. ARM64 doesn't need it.

```sh
git submodule update --init -- submodules/telegram-ios
git -C submodules/telegram-ios submodule update --init -- third-party/libvpx/libvpx
cargo test --release --locked --manifest-path core-xprojects/playback/Cargo.toml
```

`cargo build --release --locked --lib` makes `libclient_playback.a`, or `client_playback.lib` on Windows.
