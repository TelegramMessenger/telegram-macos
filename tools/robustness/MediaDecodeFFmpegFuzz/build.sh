#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
ROOT="$(cd ../../.. && pwd)"
PKG="$ROOT/packages/MediaDecodeXPC/Sources"
OUT="${FUZZ_BUILD:-$PWD/.build}"
mkdir -p "$OUT"
LIBS="$ROOT/core-xprojects"
clang -g -O1 -fno-omit-frame-pointer -fsanitize=address,undefined -fno-sanitize-recover=undefined -fblocks \
  -I"$PKG/MediaDecodeFFmpeg/include" -I"$PKG/MediaDecodeSession/include" -I"$ROOT/core-xprojects/FFmpeg/build/ffmpeg/include" -I"$ROOT/tools/robustness/FuzzDriver/Sources/FuzzDriver/include" \
  fuzz.c "$PKG/MediaDecodeFFmpeg/MediaDecodeFFmpeg.c" "$PKG/MediaDecodeSession/MediaDecodeSession.c" "$PKG/MediaDecodeSession/MediaDecodeTiming.c" "$ROOT/tools/robustness/FuzzDriver/Sources/FuzzDriver/FuzzDriver.c" \
  -L"$LIBS/FFmpeg/build/ffmpeg/lib" -L"$LIBS/libvpx/build/libvpx/lib" -L"$LIBS/libopus/build/libopus/lib" -L"$LIBS/dav1d/build/dav1d/lib" \
  -lavformat -lavcodec -lavutil -lswresample -lvpx -lopus -ldav1d -lz -lbz2 -liconv \
  -framework CoreVideo -framework CoreMedia -framework VideoToolbox -framework AudioToolbox -framework Accelerate -framework CoreFoundation -framework IOSurface -framework Security \
  -o "$OUT/fuzz_ffmpeg"
