#!/bin/bash

set -euo pipefail
unset CDPATH
set -x

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"

SOURCE_DIR="${1:-}"
BUILD_DIR="${2:-}"
PACKAGE_DIR="${3:-}"

if [ -z "$SOURCE_DIR" ] || [ -z "$BUILD_DIR" ] || [ -z "$PACKAGE_DIR" ]; then
    echo "Usage: $0 SOURCE_DIR BUILD_DIR PACKAGE_DIR"
    echo "Example: $0 /path/to/wallet-engine /path/to/build /path/to/packages/WalletEngine"
    exit 1
fi

DEPLOYMENT_TARGET="10.15"

if [ ! -f "$SOURCE_DIR/Cargo.toml" ]; then
    echo "wallet-engine sources are missing at $SOURCE_DIR"
    echo "Check out the submodule first:"
    echo "  git -C submodules/telegram-ios submodule update --init third-party/wallet-engine/wallet-engine"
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
    echo "cargo was not found. wallet-engine is a Rust library; install the toolchain pinned in"
    echo "$SOURCE_DIR/rust-toolchain.toml with:"
    echo "  curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs | sh -s -- -y --no-modify-path --profile minimal"
    echo "then re-run this script (rustup installs the pinned toolchain automatically)."
    exit 1
fi

RUSTUP_BIN="$(dirname "$CARGO_BIN")/rustup"

mkdir -p "$BUILD_DIR"

REPOSITORY_ROOT="$(cd "$(dirname "$0")/../../.." && pwd -P)"
HOST_SYSTEM="$(uname -s)"
PYTHON="${PYTHON:-python3}"
if [ "$HOST_SYSTEM" = Darwin ]; then
    . "$REPOSITORY_ROOT/buildbox/cache-paths.sh"
    telegram_configure_caches "$REPOSITORY_ROOT" "$BUILD_DIR"
    ENGINE_CARGO_DIR="$TELEGRAM_CARGO_CACHE_PATH/wallet-engine"
else
    ENGINE_CARGO_DIR="${TELEGRAM_CARGO_CACHE_PATH:-$BUILD_DIR/cargo}/wallet-engine"
fi
mkdir -p "$ENGINE_CARGO_DIR"

cd "$SOURCE_DIR"

if [ "$HOST_SYSTEM" = Darwin ]; then
for RUST_TARGET in aarch64-apple-darwin x86_64-apple-darwin; do
    if [ -x "$RUSTUP_BIN" ]; then
        "$RUSTUP_BIN" target add "$RUST_TARGET" >/dev/null 2>&1 || true
    fi
    PATH_REMAP="target.$RUST_TARGET.rustflags=[\"--remap-path-prefix=$HOME/.cargo=~/.cargo\", \"--remap-path-prefix=$REPOSITORY_ROOT=telegrammacos\"]"
    MACOSX_DEPLOYMENT_TARGET="$DEPLOYMENT_TARGET" CARGO_TARGET_DIR="$ENGINE_CARGO_DIR/lib" "$CARGO_BIN" build \
        --config "$PATH_REMAP" \
        --package wallet-engine \
        --release \
        --locked \
        --target "$RUST_TARGET"
done

lipo -create \
    "$ENGINE_CARGO_DIR/lib/aarch64-apple-darwin/release/libwallet_engine.a" \
    "$ENGINE_CARGO_DIR/lib/x86_64-apple-darwin/release/libwallet_engine.a" \
    -output "$BUILD_DIR/libwallet_engine.a"
else
    case "$HOST_SYSTEM" in
        MINGW*|MSYS*|CYGWIN*) LIBRARY=wallet_engine.lib ;;
        *) LIBRARY=libwallet_engine.a ;;
    esac
    PATH_REMAP="build.rustflags=[\"--remap-path-prefix=$HOME/.cargo=~/.cargo\", \"--remap-path-prefix=$REPOSITORY_ROOT=telegrammacos\"]"
    CARGO_TARGET_DIR="$ENGINE_CARGO_DIR/lib" "$CARGO_BIN" build --config "$PATH_REMAP" --package wallet-engine --release --locked
    if [ "$LIBRARY" = wallet_engine.lib ]; then
        LC_ALL=C sed -b 's/rust_eh_personality/rust_eh_personal_we/g' "$ENGINE_CARGO_DIR/lib/release/$LIBRARY" > "$BUILD_DIR/$LIBRARY"
    else
        cp "$ENGINE_CARGO_DIR/lib/release/$LIBRARY" "$BUILD_DIR/$LIBRARY"
        objcopy --weaken-symbol=rust_eh_personality "$BUILD_DIR/$LIBRARY"
    fi
fi

CARGO="$CARGO_BIN" CARGO_TARGET_DIR="$ENGINE_CARGO_DIR/xtask" "$CARGO_BIN" run \
    --manifest-path xtask/Cargo.toml \
    --target-dir "$ENGINE_CARGO_DIR/xtask" \
    --locked \
    -- bindings swift

BINDINGS_DIR="$(mktemp -d "$BUILD_DIR/wallet-bindings.XXXXXX")"
trap 'rm -rf "$BINDINGS_DIR"' EXIT
cp "$SOURCE_DIR/bindings/swift/Sources/WalletEngineFFI/WalletEngineFFI.swift" "$BINDINGS_DIR/full.swift"

"$PYTHON" -I "$SCRIPT_DIR/apply-ffi-availability.py" \
    "$SCRIPT_DIR/ffi-availability.txt" \
    "$BINDINGS_DIR/full.swift"
"$PYTHON" -I "$SCRIPT_DIR/prune-ffi.py" \
    "$SCRIPT_DIR/ffi-allowlist.txt" \
    "$BINDINGS_DIR/full.swift" > "$BINDINGS_DIR/pruned.swift"

HEADERS_DIR="$BUILD_DIR/headers"
rm -rf "$HEADERS_DIR"
mkdir -p "$HEADERS_DIR"
cp "$SOURCE_DIR/bindings/swift/Sources/wallet_engineFFI/wallet_engineFFI.h" "$HEADERS_DIR/"
cp "$SOURCE_DIR/bindings/swift/Sources/wallet_engineFFI/module.modulemap" "$HEADERS_DIR/"

if [ "$HOST_SYSTEM" = Darwin ]; then
rm -rf "$PACKAGE_DIR/wallet_engineFFI.xcframework"
xcodebuild -create-xcframework \
    -library "$BUILD_DIR/libwallet_engine.a" \
    -headers "$HEADERS_DIR" \
    -output "$PACKAGE_DIR/wallet_engineFFI.xcframework"

lipo -info "$BUILD_DIR/libwallet_engine.a"
else
    mkdir -p "$PACKAGE_DIR/Sources/wallet_engineFFI"
    cp "$HEADERS_DIR"/* "$PACKAGE_DIR/Sources/wallet_engineFFI/"
fi
mkdir -p "$PACKAGE_DIR/Sources/WalletEngineFFI"
mv "$BINDINGS_DIR/full.swift" "$BUILD_DIR/WalletEngineFFI.swift"
if [ ! -f "$PACKAGE_DIR/Sources/WalletEngineFFI/WalletEngineFFI.swift" ] || ! cmp -s "$BINDINGS_DIR/pruned.swift" "$PACKAGE_DIR/Sources/WalletEngineFFI/WalletEngineFFI.swift"; then
    mv "$BINDINGS_DIR/pruned.swift" "$PACKAGE_DIR/Sources/WalletEngineFFI/WalletEngineFFI.swift"
fi
echo "wallet-engine artifacts updated in $PACKAGE_DIR"
