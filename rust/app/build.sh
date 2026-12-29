#!/bin/bash
set -euo pipefail
unset CDPATH

APP="$(cd "$(dirname "$0")" && pwd)"
TARGETS="${CARGO_TARGET_DIR:-$APP/../target}"
PATH="$PATH:$HOME/.cargo/bin"

fail() { echo "error: $1" >&2; exit 1; }

link_with_msvc() {
    local link folder
    link="$(command -v link.exe 2>/dev/null)" || return 0
    [ "$link" -ef /usr/bin/link.exe ] || return 0
    local -a folders
    IFS=: read -r -a folders <<< "$PATH"
    for folder in "${folders[@]}"; do
        if [ -n "$folder" ] && [ -f "$folder/link.exe" ] && [ -f "$folder/cl.exe" ]; then
            PATH="$folder:$PATH"
            return 0
        fi
    done
    return 0
}

build() {
    local kind="$1"
    shift
    if [ "${LOOM_DEVELOPER_CLI:-}" = 1 ]; then set -- --features developer-cli "$@"; fi
    cargo rustc --manifest-path "$APP/Cargo.toml" --target-dir "$TARGETS" --package telegram-rust --lib --crate-type "$kind" --release --locked --offline --quiet "$@" || fail "the Rust library of Telegram didn't build"
}

command -v cargo > /dev/null || fail "Telegram has parts in Rust and cargo is missing: install it from https://rustup.rs"

cd "$APP"
libraries=()
output_dir="$APP/build"
if [ "${LOOM_DEVELOPER_CLI:-}" = 1 ]; then output_dir="${LOOM_RUST_LIBRARY:?missing Rust CLI library folder}"; fi
output="$output_dir/libloom_bridge.a"
case "$(uname -s)" in
    Darwin)
        output="$output_dir/libloom_bridge.dylib"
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
        archive=$(build staticlib --message-format=json-render-diagnostics | python3 -c '
import json
import sys
from pathlib import Path

archives = set()
manifest = Path(sys.argv[1]).resolve()
for line in sys.stdin:
    if not line.startswith("{"):
        continue
    event = json.loads(line)
    if event.get("reason") == "compiler-artifact" and Path(event["manifest_path"]).resolve() == manifest:
        archives.update(Path(name) for name in event["filenames"] if Path(name).name == "libtelegram_rust.a")
if len(archives) != 1:
    sys.exit("Cargo did not report exactly one libtelegram_rust.a for " + sys.argv[1])
archive = archives.pop()
if not archive.is_file():
    sys.exit(f"Cargo reported libtelegram_rust.a at {archive}, but the file is missing")
print(archive)
' "$APP/Cargo.toml")
        libraries=("${archive%.a}.functions.a")
        mkdir -p "$output_dir"
        bash "$APP/../../core-xprojects/keep-c-functions.sh" "$archive" "${libraries[0]}" '^(loom|telegram)_'
        ;;
    *)
        link_with_msvc
        target="$(cargo -vV | sed -n 's/^host: \([[:alnum:]_.-]*\)[[:space:]]*$/\1/p')"
        [ -n "$target" ] || fail "Could not determine the native target from cargo -vV"
        build staticlib --target "$target"
        libraries=("$TARGETS/$target/release/telegram_rust.lib")
        output="$output_dir/loom_bridge.lib"
        ;;
esac

mkdir -p "$output_dir"
made="$(mktemp "$output.XXXXXX")"
trap 'rm -f "$made"' EXIT
if [ "${#libraries[@]}" != 1 ]; then lipo -create "${libraries[@]}" -output "$made"
elif [ "${output##*.}" = lib ]; then LC_ALL=C sed -b 's/rust_eh_personality/rust_eh_personal_tr/g' "${libraries[0]}" > "$made"
else cp "${libraries[0]}" "$made"; fi
chmod 755 "$made"
cmp -s "$made" "$output" || mv "$made" "$output"
