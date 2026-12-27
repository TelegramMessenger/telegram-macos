#!/bin/bash
set -euo pipefail

APP="$(cd "$(dirname "$0")" && pwd)"
TARGETS="${CARGO_TARGET_DIR:-$APP/../target}"
PATH="$PATH:$HOME/.cargo/bin"

fail() { echo "error: $1" >&2; exit 1; }

build() {
    local kind="$1"
    shift
    cargo rustc --manifest-path "$APP/Cargo.toml" --target-dir "$TARGETS" --package telegram-rust --lib --crate-type "$kind" --release --locked --offline --quiet "$@" || fail "the Rust library of Telegram didn't build"
}

command -v cargo > /dev/null || fail "Telegram has parts in Rust and cargo is missing: install it from https://rustup.rs"

cd "$APP"
libraries=()
output="$APP/build/libloom_bridge.a"
case "$(uname -s)" in
    Darwin)
        output="$APP/build/libloom_bridge.dylib"
        for architecture in ${*:-${ARCHS:-$(uname -m)}}; do
            case "$architecture" in
                arm64) target=aarch64-apple-darwin; oldest=11.0 ;;
                x86_64) target=x86_64-apple-darwin; oldest=10.13 ;;
                *) fail "no Rust library for $architecture" ;;
            esac
            [ -d "$(rustc --print target-libdir --target "$target")" ] || fail "Rust can't build for $architecture yet: rustup target add $target"
            MACOSX_DEPLOYMENT_TARGET="$oldest" build cdylib --target "$target" -- -C link-arg=-Wl,-install_name,@rpath/libloom_bridge.dylib
            libraries+=("$TARGETS/$target/release/libtelegram_rust.dylib")
        done
        ;;
    Linux)
        build staticlib
        libraries=("$TARGETS/release/libtelegram_rust.functions.a")
        bash "$APP/../../core-xprojects/keep-c-functions.sh" "$TARGETS/release/libtelegram_rust.a" "${libraries[0]}" '^(loom|telegram)_'
        ;;
    *) build staticlib; libraries=("$TARGETS/release/telegram_rust.lib"); output="$APP/build/loom_bridge.lib" ;;
esac

mkdir -p "$APP/build"
made="$(mktemp "$output.XXXXXX")"
trap 'rm -f "$made"' EXIT
if [ "${#libraries[@]}" = 1 ]; then cp "${libraries[0]}" "$made"; else lipo -create "${libraries[@]}" -output "$made"; fi
chmod 755 "$made"
cmp -s "$made" "$output" || mv "$made" "$output"
