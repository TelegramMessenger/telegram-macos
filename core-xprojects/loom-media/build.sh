#!/bin/bash

set -euo pipefail
unset CDPATH

ROOT="$(cd "$(dirname "$0")/../.." && pwd -P)"
MANIFEST="$ROOT/packages/Loom/Devkit/media/Cargo.toml"
BUILD_DIR="$ROOT/core-xprojects/loom-media/build"
export PATH="$PATH:$HOME/.cargo/bin"
# On Windows ImageDecodeService links the Rust library of Telegram too, and one program can't hold two
# static Rust libraries: loom_media is a DLL there, with loom_media.lib as its import library.
case "$(uname -s)" in
    MINGW* | MSYS*) FILES=(loom_media.dll:loom_media.dll loom_media.dll.lib:loom_media.lib) ;;
    *) FILES=(libloom_media.a:libloom_media.a) ;;
esac

fail() { echo "$1" >&2; exit 1; }
[ -f "$MANIFEST" ] || fail "loom_media is missing. Check out the submodule first: git submodule update --init -- packages/Loom"
command -v cargo >/dev/null || fail "cargo was not found. loom_media is a Rust library; install Rust 1.88 or newer from https://rustup.rs"

cargo build --release --locked --lib --manifest-path "$MANIFEST" --target-dir "$BUILD_DIR/cargo"
for file in "${FILES[@]}"; do
    cp "$BUILD_DIR/cargo/release/${file%:*}" "$BUILD_DIR/${file#*:}"
done
echo "loom_media is ready. SwiftPM may still remember that it was missing: run swift package purge-cache once in packages/ImageDecodeXPC (it also empties the shared download cache)"
