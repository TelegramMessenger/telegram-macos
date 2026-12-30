#!/bin/bash

set -euo pipefail
unset CDPATH
set -x

SOURCE_DIR="${1:-}"
BUILD_DIR="${2:-}"

if [ -z "$SOURCE_DIR" ] || [ -z "$BUILD_DIR" ]; then
    echo "Usage: $0 SOURCE_DIR BUILD_DIR"
    echo "Example: $0 /path/to/third-party/speech-native /path/to/core-xprojects/speech-native/build"
    exit 1
fi

DEPLOYMENT_TARGET="10.13"

if [ ! -f "$SOURCE_DIR/Cargo.toml" ]; then
    echo "speech-native sources are missing at $SOURCE_DIR"
    exit 1
fi

mkdir -p "$BUILD_DIR"
SOURCE_DIR="$(cd "$SOURCE_DIR" && pwd)"
BUILD_DIR="$(cd "$BUILD_DIR" && pwd)"
REPOSITORY_ROOT="$(cd "$(dirname "$0")/../../.." && pwd -P)"
TOOLCHAIN_FILE="$REPOSITORY_ROOT/submodules/telegram-ios/third-party/mtproto-engine/rust-toolchain.toml"
TINYASR_PATCHES="$REPOSITORY_ROOT/submodules/telegram-ios/third-party/tinyasr/patches"

if [ ! -f "$TOOLCHAIN_FILE" ]; then
    echo "$TOOLCHAIN_FILE is missing."
    echo "Check out the telegram-ios submodule first:"
    echo "  git submodule update --init submodules/telegram-ios"
    exit 1
fi

TOOLCHAIN="$(sed -n 's/^channel *= *"\(.*\)"/\1/p' "$TOOLCHAIN_FILE")"
test -n "$TOOLCHAIN"

export PATH="$PATH:/opt/homebrew/bin:/usr/local/bin:/opt/homebrew/opt/rustup/bin:/usr/local/opt/rustup/bin:$HOME/.cargo/bin"

if [ -n "${CARGO:-}" ]; then
    CARGO_BIN="$CARGO"
elif command -v cargo >/dev/null 2>&1; then
    CARGO_BIN="$(command -v cargo)"
elif [ -x "$HOME/.cargo/bin/cargo" ]; then
    CARGO_BIN="$HOME/.cargo/bin/cargo"
else
    echo "cargo was not found. speech-native is a Rust library; install the toolchain pinned in"
    echo "$TOOLCHAIN_FILE with:"
    echo "  curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs | sh -s -- -y --no-modify-path --profile minimal"
    exit 1
fi

RUSTUP_BIN="$(dirname "$CARGO_BIN")/rustup"
if [ ! -x "$RUSTUP_BIN" ] && command -v rustup >/dev/null 2>&1; then
    RUSTUP_BIN="$(command -v rustup)"
fi

if [ -x "$RUSTUP_BIN" ] && ! "$RUSTUP_BIN" run "$TOOLCHAIN" rustc --version >/dev/null 2>&1; then
    "$RUSTUP_BIN" toolchain install "$TOOLCHAIN" --profile minimal
fi

if [ "$(uname -s)" = Darwin ]; then
    . "$REPOSITORY_ROOT/buildbox/cache-paths.sh"
    telegram_configure_caches "$REPOSITORY_ROOT" "$BUILD_DIR"
    ENGINE_CARGO_DIR="$TELEGRAM_CARGO_CACHE_PATH/speech-native"
else
    ENGINE_CARGO_DIR="${TELEGRAM_CARGO_CACHE_PATH:-$BUILD_DIR/cargo}/speech-native"
fi
mkdir -p "$ENGINE_CARGO_DIR/upstream" "$ENGINE_CARGO_DIR/src"

cp "$SOURCE_DIR/Cargo.toml" "$ENGINE_CARGO_DIR/"
cp "$SOURCE_DIR/src/lib.rs" "$ENGINE_CARGO_DIR/src/"

fetch_source() {
    local name="$1" revision="$2" checkout="$ENGINE_CARGO_DIR/upstream/$1"
    if [ -d "$checkout/.git" ] && [ "$(git -C "$checkout" rev-parse HEAD)" = "$revision" ]; then
        if [ ! -f "$checkout/Cargo.toml" ] || [ ! -f "$checkout/src/lib.rs" ]; then
            git -C "$checkout" ls-files --deleted -z -- Cargo.toml include src |
                git -C "$checkout" checkout-index --stdin -z
        fi
        return
    fi

    local stage
    stage="$(mktemp -d "$ENGINE_CARGO_DIR/upstream/$name.XXXXXX")"
    git -C "$stage" init -q
    git -C "$stage" config core.autocrlf false
    git -C "$stage" remote add origin "https://github.com/dkaraush/$name.git"
    MSYS2_ARG_CONV_EXCL="/Cargo.toml;/include/;/src/" git -C "$stage" sparse-checkout set --no-cone /Cargo.toml /include/ /src/
    git -C "$stage" fetch --depth=1 --filter=blob:none origin "$revision"
    git -C "$stage" checkout --quiet --detach FETCH_HEAD
    [ "$(git -C "$stage" rev-parse HEAD)" = "$revision" ]
    rm -rf "$checkout"
    mv "$stage" "$checkout"
}

fetch_source tinyasr 529f4b15dcef77c7f05787aa0f056b9a29fc5dc5
fetch_source tinylid 64739ceb84a49d2b57bf2b017ac5a70cb6659a4f

rm -rf "$ENGINE_CARGO_DIR/patched"
mkdir -p "$ENGINE_CARGO_DIR/patched/tinyasr"
cp -R "$ENGINE_CARGO_DIR/upstream/tinyasr/Cargo.toml" "$ENGINE_CARGO_DIR/upstream/tinyasr/include" "$ENGINE_CARGO_DIR/upstream/tinyasr/src" "$ENGINE_CARGO_DIR/patched/tinyasr/"
for patch_file in "$TINYASR_PATCHES"/[0-9][0-9][0-9][0-9]-*.patch; do
    patch -p1 -s -F0 -d "$ENGINE_CARGO_DIR/patched/tinyasr" < "$patch_file"
done

if [ "$(uname -s)" != Darwin ]; then
    RUST_TARGET="$(RUSTUP_TOOLCHAIN="$TOOLCHAIN" "$CARGO_BIN" -vV | sed -n 's/^host: *//p' | tr -d '\r')"
    case "$RUST_TARGET" in
        *-windows-msvc)
            LIBRARY=telegram_speech.lib
            export CARGO_PROFILE_RELEASE_LTO=off
            ;;
        *) LIBRARY=libtelegram_speech.a ;;
    esac
    RUSTUP_TOOLCHAIN="$TOOLCHAIN" "$CARGO_BIN" build \
        --release \
        --offline \
        --manifest-path "$ENGINE_CARGO_DIR/Cargo.toml" \
        --target-dir "$ENGINE_CARGO_DIR/target" \
        --target "$RUST_TARGET"
    if [ "$LIBRARY" = telegram_speech.lib ]; then
        LC_ALL=C sed -b 's/rust_eh_personality/rust_eh_personal_sp/g' "$ENGINE_CARGO_DIR/target/$RUST_TARGET/release/$LIBRARY" > "$BUILD_DIR/$LIBRARY"
    else
        "$REPOSITORY_ROOT/core-xprojects/keep-c-functions.sh" "$ENGINE_CARGO_DIR/target/$RUST_TARGET/release/$LIBRARY" "$BUILD_DIR/$LIBRARY" '^(tinyasr|tinylid|telegram_speech)_'
    fi
    echo "speech-native artifacts updated in $BUILD_DIR"
    exit 0
fi

for RUST_TARGET in aarch64-apple-darwin x86_64-apple-darwin; do
    if [ -x "$RUSTUP_BIN" ]; then
        "$RUSTUP_BIN" target add --toolchain "$TOOLCHAIN" "$RUST_TARGET" >/dev/null 2>&1 || true
    fi
    PATH_REMAP="target.$RUST_TARGET.rustflags=[\"--remap-path-prefix=$HOME/.cargo=~/.cargo\", \"--remap-path-prefix=$REPOSITORY_ROOT=telegrammacos\"]"
    RUSTUP_TOOLCHAIN="$TOOLCHAIN" MACOSX_DEPLOYMENT_TARGET="$DEPLOYMENT_TARGET" "$CARGO_BIN" build \
        --config "$PATH_REMAP" \
        --release \
        --offline \
        --manifest-path "$ENGINE_CARGO_DIR/Cargo.toml" \
        --target-dir "$ENGINE_CARGO_DIR/target" \
        --target "$RUST_TARGET"
done

MERGED_LIBRARY="$(mktemp "$BUILD_DIR/libtelegram_speech.XXXXXX")"
trap 'rm -f "$MERGED_LIBRARY"' EXIT
lipo -create \
    "$ENGINE_CARGO_DIR/target/aarch64-apple-darwin/release/libtelegram_speech.a" \
    "$ENGINE_CARGO_DIR/target/x86_64-apple-darwin/release/libtelegram_speech.a" \
    -output "$MERGED_LIBRARY"

if ! cmp -s "$MERGED_LIBRARY" "$BUILD_DIR/libtelegram_speech.a"; then
    mv "$MERGED_LIBRARY" "$BUILD_DIR/libtelegram_speech.a"
fi

(cd "$BUILD_DIR" && shasum -a 256 libtelegram_speech.a > manifest.sha256)

lipo -info "$BUILD_DIR/libtelegram_speech.a"
echo "speech-native artifacts updated in $BUILD_DIR"
