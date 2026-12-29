#!/bin/sh

set -e
unset CDPATH
set -x

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/../.." && pwd)"
SOURCE_DIR="$ROOT_DIR/submodules/tinyasr"
ENGINE_TOOLCHAIN_FILE="$ROOT_DIR/submodules/telegram-ios/third-party/mtproto-engine/rust-toolchain.toml"
BUILD_DIR="$SCRIPT_DIR/build"
DEPLOYMENT_TARGET="10.13"

if [ ! -f "$SOURCE_DIR/Cargo.toml" ]; then
    echo "tinyasr sources are missing at $SOURCE_DIR"
    echo "Check out the submodule first:"
    echo "  git submodule update --init submodules/tinyasr"
    exit 1
fi

if [ ! -f "$ENGINE_TOOLCHAIN_FILE" ]; then
    echo "$ENGINE_TOOLCHAIN_FILE is missing."
    echo "tinyasr is built with the same Rust toolchain as mtproto-engine, wallet-engine and tlottie."
    exit 1
fi

TOOLCHAIN="$(sed -n 's/^channel *= *"\(.*\)"/\1/p' "$ENGINE_TOOLCHAIN_FILE")"

if [ -n "${CARGO:-}" ]; then
    CARGO_BIN="$CARGO"
elif command -v cargo >/dev/null 2>&1; then
    CARGO_BIN="$(command -v cargo)"
elif [ -x "$HOME/.cargo/bin/cargo" ]; then
    CARGO_BIN="$HOME/.cargo/bin/cargo"
else
    echo "cargo was not found. tinyasr is a Rust library; install the toolchain with:"
    echo "  curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs | sh -s -- -y --no-modify-path --profile minimal"
    exit 1
fi

RUSTUP_BIN="$(dirname "$CARGO_BIN")/rustup"

if [ -x "$RUSTUP_BIN" ] && ! "$RUSTUP_BIN" run "$TOOLCHAIN" rustc --version >/dev/null 2>&1; then
    "$RUSTUP_BIN" toolchain install "$TOOLCHAIN" --profile minimal >/dev/null 2>&1
fi

mkdir -p "$BUILD_DIR/source"
rm -rf "$BUILD_DIR/source/src"
cp -Rp "$SOURCE_DIR/Cargo.toml" "$SOURCE_DIR/src" "$BUILD_DIR/source/"

HOST_LIBRARY=""
CRATE_TYPE=staticlib
case "$(uname -s)" in
    Darwin) RUST_TARGETS="aarch64-apple-darwin x86_64-apple-darwin" ;;
    Linux) HOST_LIBRARY=linux/libtinyasr.a ;;
    *)
        . "$SCRIPT_DIR/../windows-msvc-path.sh"
        HOST_LIBRARY=windows/tinyasr.dll; CRATE_TYPE=cdylib
        ;;
esac
if [ -n "$HOST_LIBRARY" ]; then
    RUST_TARGETS="$(RUSTUP_TOOLCHAIN="$TOOLCHAIN" "$CARGO_BIN" -vV | sed -n 's/^host: *//p')"
fi

INSTALLED_TARGETS=""
if [ -x "$RUSTUP_BIN" ]; then
    INSTALLED_TARGETS="$("$RUSTUP_BIN" target list --installed --toolchain "$TOOLCHAIN")"
fi

for RUST_TARGET in $RUST_TARGETS; do
    if [ -x "$RUSTUP_BIN" ] && ! printf '%s\n' "$INSTALLED_TARGETS" | grep -qx "$RUST_TARGET"; then
        "$RUSTUP_BIN" target add --toolchain "$TOOLCHAIN" "$RUST_TARGET" >/dev/null 2>&1
    fi
    RUSTUP_TOOLCHAIN="$TOOLCHAIN" MACOSX_DEPLOYMENT_TARGET="$DEPLOYMENT_TARGET" CARGO_TARGET_DIR="$BUILD_DIR/lib" "$CARGO_BIN" rustc \
        --manifest-path "$BUILD_DIR/source/Cargo.toml" \
        --lib \
        --release \
        --offline \
        --features c-api \
        --crate-type "$CRATE_TYPE" \
        --target "$RUST_TARGET" \
        --config 'profile.release.lto=false'
done

if [ -n "$HOST_LIBRARY" ]; then
    mkdir -p "$BUILD_DIR/$(dirname "$HOST_LIBRARY")"
    ARTIFACT="$BUILD_DIR/lib/$RUST_TARGETS/release/$(basename "$HOST_LIBRARY")"
    cp "$ARTIFACT" "$BUILD_DIR/$HOST_LIBRARY"
    [ "$CRATE_TYPE" = staticlib ] || cp "$ARTIFACT.lib" "$BUILD_DIR/${HOST_LIBRARY%.dll}.lib"
    exit 0
fi

MERGED_LIBRARY="$(mktemp "$BUILD_DIR/libtinyasr.XXXXXX")"
trap 'rm -f "$MERGED_LIBRARY"' EXIT
lipo -create \
    "$BUILD_DIR/lib/aarch64-apple-darwin/release/libtinyasr.a" \
    "$BUILD_DIR/lib/x86_64-apple-darwin/release/libtinyasr.a" \
    -output "$MERGED_LIBRARY"

if ! cmp -s "$MERGED_LIBRARY" "$BUILD_DIR/libtinyasr.a"; then
    mv "$MERGED_LIBRARY" "$BUILD_DIR/libtinyasr.a"
fi

lipo -info "$BUILD_DIR/libtinyasr.a"
