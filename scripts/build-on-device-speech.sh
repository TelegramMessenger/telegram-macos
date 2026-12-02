#!/bin/bash
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
build="${1:?pass a build output directory}"
shift

toolchain_file="$root/submodules/telegram-ios/third-party/mtproto-engine/rust-toolchain.toml"
toolchain="$(sed -n 's/^channel *= *"\(.*\)"/\1/p' "$toolchain_file")"
test -n "$toolchain"

targets=()
for arch in "$@"; do
    case "$arch" in
        arm64) targets+=(aarch64-apple-darwin) ;;
        x86_64) targets+=(x86_64-apple-darwin) ;;
        *) echo "Unsupported speech architecture: $arch" >&2; exit 1 ;;
    esac
done
test "${#targets[@]}" -gt 0

fingerprint="$( (cat "$root/third-party/speech-native/Cargo.toml" "$root/third-party/speech-native/src/lib.rs" "$0"; echo "$toolchain ${targets[*]}") | shasum -a 256 | cut -d' ' -f1)"
if [[ -f "$build/libtelegram_speech.a" ]] && [[ "$(cat "$build/stamp" 2>/dev/null)" = "$fingerprint" ]]; then
    exit 0
fi

mkdir -p "$build/upstream"
build="$(cd "$build" && pwd)"
cp "$root/third-party/speech-native/Cargo.toml" "$build/"
mkdir -p "$build/src"
cp "$root/third-party/speech-native/src/lib.rs" "$build/src/"
export PATH="$PATH:/opt/homebrew/bin:/usr/local/bin:/opt/homebrew/opt/rustup/bin:/usr/local/opt/rustup/bin:$HOME/.cargo/bin"

if command -v rustup >/dev/null 2>&1; then
    rustup run "$toolchain" rustc --version >/dev/null 2>&1 || rustup toolchain install "$toolchain" --profile minimal
fi
export RUSTUP_TOOLCHAIN="$toolchain"

fetch_source() {
    local name="$1" revision="$2" checkout="$build/upstream/$1"
    if [[ -d "$checkout/.git" ]] && [[ "$(git -C "$checkout" rev-parse HEAD)" = "$revision" ]]; then
        return
    fi

    local stage
    stage="$(mktemp -d "$build/upstream/$name.XXXXXX")"
    git -C "$stage" init -q
    git -C "$stage" remote add origin "https://github.com/dkaraush/$name.git"
    git -C "$stage" sparse-checkout set --no-cone /Cargo.toml /include/ /src/
    git -C "$stage" fetch --depth=1 --filter=blob:none origin "$revision"
    git -C "$stage" checkout --quiet --detach FETCH_HEAD
    [[ "$(git -C "$stage" rev-parse HEAD)" = "$revision" ]]
    rm -rf "$checkout"
    mv "$stage" "$checkout"
}

fetch_source tinyasr d5736610baae3a91e4373e990dd4f6731240cfa8
fetch_source tinylid 68b7c9df54c457ace0e001d5edc4e6729984affa

rm -f "$build/stamp"

if command -v rustup >/dev/null 2>&1; then
    rustup target add --toolchain "$toolchain" "${targets[@]}"
fi

libraries=()
for target in "${targets[@]}"; do
    cargo build --release --offline --manifest-path "$build/Cargo.toml" \
        --target-dir "$build/target" --target "$target"
    libraries+=("$build/target/$target/release/libtelegram_speech.a")
done
xcrun lipo -create "${libraries[@]}" -output "$build/libtelegram_speech.a.tmp"
mv "$build/libtelegram_speech.a.tmp" "$build/libtelegram_speech.a"
echo "$fingerprint" > "$build/stamp"
