#!/bin/bash

set -euo pipefail
unset CDPATH

ROOT="$(cd "$(dirname "$0")/../.." && pwd -P)"
MANIFEST="$ROOT/packages/Loom/Devkit/media/Cargo.toml"
BUILD_DIR="$ROOT/core-xprojects/loom-media/build"
export PATH="$PATH:$HOME/.cargo/bin"
case "$(uname -s)" in
    MINGW* | MSYS*) LIBRARY=loom_media.lib ;;
    *) LIBRARY=libloom_media.a ;;
esac

fail() { echo "$1" >&2; exit 1; }
[ -f "$MANIFEST" ] || fail "loom_media is missing. Check out the submodule first: git submodule update --init -- packages/Loom"
command -v cargo >/dev/null || fail "cargo was not found. loom_media is a Rust library; install Rust 1.88 or newer from https://rustup.rs"

cargo build --release --locked --lib --manifest-path "$MANIFEST" --target-dir "$BUILD_DIR/cargo"
cp "$BUILD_DIR/cargo/release/$LIBRARY" "$BUILD_DIR/"
echo "loom_media is ready. SwiftPM may still remember that it was missing: run swift package purge-cache once in packages/ImageDecodeXPC (it also empties the shared download cache)"
