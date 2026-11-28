#!/bin/sh

set -e

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/../.." && pwd)"
SOURCE_DIR="$ROOT_DIR/third-party/twidget/litehtml/html5"
ENGINE_TOOLCHAIN_FILE="$ROOT_DIR/submodules/telegram-ios/third-party/mtproto-engine/rust-toolchain.toml"
BUILD_DIR="$SCRIPT_DIR/build"
XCFRAMEWORK="$SOURCE_DIR/LiteHTMLParser.xcframework"
STAMP_FILE="$BUILD_DIR/stamp"

if [ ! -f "$SOURCE_DIR/build-xcframework.sh" ]; then
    echo "litehtml's html5ever parser is missing at $SOURCE_DIR"
    echo "Check out the twidget submodule first:"
    echo "  git submodule update --init third-party/twidget"
    exit 1
fi

if [ ! -f "$ENGINE_TOOLCHAIN_FILE" ]; then
    echo "$ENGINE_TOOLCHAIN_FILE is missing."
    echo "The litehtml parser is linked next to the Rust engines and uses the same Rust toolchain."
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
    echo "cargo was not found. The litehtml parser is a Rust library; install the toolchain with:"
    echo "  curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs | sh -s -- -y --no-modify-path --profile minimal"
    exit 1
fi

RUSTUP_BIN="$(dirname "$CARGO_BIN")/rustup"
if [ -x "$RUSTUP_BIN" ] && ! "$RUSTUP_BIN" run "$TOOLCHAIN" rustc --version >/dev/null 2>&1; then
    "$RUSTUP_BIN" toolchain install "$TOOLCHAIN" --profile minimal >/dev/null 2>&1
fi
if [ -x "$RUSTUP_BIN" ]; then
    "$RUSTUP_BIN" target add --toolchain "$TOOLCHAIN" aarch64-apple-darwin x86_64-apple-darwin >/dev/null 2>&1 || true
fi

mkdir -p "$BUILD_DIR"
SOURCE_FINGERPRINT="$( (cd "$SOURCE_DIR" && find Cargo.toml Cargo.lock build-xcframework.sh core ffi compat tools vendor -type f -not -path "*/target/*" | LC_ALL=C sort | xargs shasum -a 256; echo "$TOOLCHAIN") | shasum -a 256 | cut -d' ' -f1)"

if [ -f "$STAMP_FILE" ] && [ "$(cat "$STAMP_FILE")" = "$SOURCE_FINGERPRINT" ] && [ -f "$SOURCE_DIR/LiteHTMLParser.sha256" ] \
    && (cd "$SOURCE_DIR" && shasum -a 256 -s -c LiteHTMLParser.sha256); then
    echo "litehtml parser is up to date"
    exit 0
fi

rm -f "$STAMP_FILE"
RUSTUP_TOOLCHAIN="$TOOLCHAIN" CARGO="$CARGO_BIN" sh "$SOURCE_DIR/build-xcframework.sh" "$BUILD_DIR"
test -d "$XCFRAMEWORK"
echo "$SOURCE_FINGERPRINT" > "$STAMP_FILE"
