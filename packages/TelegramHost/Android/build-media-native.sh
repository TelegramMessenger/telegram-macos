#!/usr/bin/env bash
# Build a small helper-only DSO whose decoder and Telegram FFI share a single Rust handle table.
set -euo pipefail
root=$(cd "$(dirname "$0")/../../.." && pwd)
media="$root/packages/TelegramHost/Android/media-native"
out=${1:?provide a build directory}
features=${2:?provide the Android helper feature}
abi=${ANDROID_ABI:-arm64-v8a}
case "$abi" in arm64-v8a) target=aarch64-linux-android ;; x86_64) target=x86_64-linux-android ;; *) echo "Unsupported Android ABI: $abi" >&2; exit 2 ;; esac
mkdir -p "$out/lib"; out=$(cd "$out" && pwd)
# The C++ adapter includes the header from precisely the source compiled here.
if [[ ! -e "$root/submodules/tlottie/.git" ]]; then
    git -C "$root" -c url.https://github.com/.insteadOf=git@github.com: submodule update --init --depth 1 -- submodules/tlottie
fi
pin=$(git -C "$root" rev-parse HEAD:submodules/tlottie)
[[ $(git -C "$root/submodules/tlottie" rev-parse HEAD) == "$pin" && -s "$root/submodules/tlottie/include/tlottie.h" ]] &&
    grep -Fq "tlottie?rev=$pin#$pin" "$media/Cargo.lock" || { echo 'tlottie source/header pin mismatch' >&2; exit 1; }
cd "$media"
cargo ndk -t "$abi" --platform 28 rustc --release --lib \
    --features "$features" --target-dir "$out/target" -- -C link-arg=-Wl,-soname,libtelegram_rust.so
cp "$out/target/$target/release/libtelegram_media.so" "$out/lib/libtelegram_rust.so"
