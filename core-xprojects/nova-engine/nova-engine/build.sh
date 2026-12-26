#!/bin/bash

set -euo pipefail
unset CDPATH
set -x

SOURCE_DIR="${1:-}"
BUILD_DIR="${2:-}"
PACKAGE_DIR="${3:-}"

if [ -z "$SOURCE_DIR" ] || [ -z "$BUILD_DIR" ] || [ -z "$PACKAGE_DIR" ]; then
    echo "Usage: $0 SOURCE_DIR BUILD_DIR PACKAGE_DIR"
    echo "Example: $0 /path/to/submodules/nova /path/to/build /path/to/third-party/widget-sandbox/packages/nova-engine"
    exit 1
fi

if [ ! -f "$SOURCE_DIR/Cargo.lock" ] || [ ! -f "$SOURCE_DIR/safe/embed/build-xcframework.sh" ]; then
    echo "nova sources are missing at $SOURCE_DIR"
    echo "Check out the nova submodule first:"
    echo "  git submodule update --init submodules/nova"
    exit 1
fi

mkdir -p "$BUILD_DIR" "$PACKAGE_DIR"
SOURCE_DIR="$(cd "$SOURCE_DIR" && pwd)"
BUILD_DIR="$(cd "$BUILD_DIR" && pwd)"
PACKAGE_DIR="$(cd "$PACKAGE_DIR" && pwd)"

if [ -n "${CARGO:-}" ]; then
    CARGO_BIN="$CARGO"
elif command -v cargo >/dev/null 2>&1; then
    CARGO_BIN="$(command -v cargo)"
elif [ -x "$HOME/.cargo/bin/cargo" ]; then
    CARGO_BIN="$HOME/.cargo/bin/cargo"
else
    echo "cargo was not found. nova is a Rust library; install the toolchain pinned in"
    echo "$SOURCE_DIR/rust-toolchain.toml with:"
    echo "  curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs | sh -s -- -y --no-modify-path --profile minimal"
    echo "then re-run this script (rustup installs the pinned toolchain automatically)."
    exit 1
fi

REPOSITORY_ROOT="$(cd "$(dirname "$0")/../../.." && pwd -P)"
if [ "$(uname -s)" = Linux ]; then
    CARGO="$CARGO_BIN" "$REPOSITORY_ROOT/core-xprojects/nova-engine/nova-engine/build-linux.sh" "$SOURCE_DIR" "$BUILD_DIR" "$PACKAGE_DIR"
    exit 0
fi
case "$(uname -s)" in
    MINGW* | MSYS*)
        CARGO="$CARGO_BIN" "$REPOSITORY_ROOT/core-xprojects/nova-engine/nova-engine/build-windows.sh" "$SOURCE_DIR" "$BUILD_DIR" "$PACKAGE_DIR"
        exit 0
        ;;
esac
. "$REPOSITORY_ROOT/buildbox/cache-paths.sh"
telegram_configure_caches "$REPOSITORY_ROOT" "$BUILD_DIR"
ENGINE_CARGO_DIR="$TELEGRAM_CARGO_CACHE_PATH/nova-engine"
mkdir -p "$ENGINE_CARGO_DIR"
rm -rf "$BUILD_DIR/target"
ln -s "$ENGINE_CARGO_DIR" "$BUILD_DIR/target"

CARGO="$CARGO_BIN" sh "$SOURCE_DIR/safe/embed/build-xcframework.sh" "$PACKAGE_DIR" "$BUILD_DIR"

echo "nova-engine artifacts updated in $PACKAGE_DIR"
