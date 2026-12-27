#!/usr/bin/env bash
# Build a small helper-only DSO whose decoder and Telegram FFI share a single Rust handle table.
set -euo pipefail
root=$(cd "$(dirname "$0")/../../.." && pwd)
out=${1:?provide a build directory}
features=${2:?provide the Android helper feature}
abi=${ANDROID_ABI:-arm64-v8a}
case "$abi" in arm64-v8a) target=aarch64-linux-android ;; x86_64) target=x86_64-linux-android ;; *) echo "Unsupported Android ABI: $abi" >&2; exit 2 ;; esac
mkdir -p "$out/lib"; out=$(cd "$out" && pwd)
cd "$root/rust/app"
cargo ndk -t "$abi" --platform 28 build --locked --release --lib --package telegram-rust \
    --features "$features" --target-dir "$out/target" --manifest-path "$root/rust/app/Cargo.toml"
cp "$out/target/$target/release/libtelegram_rust.so" "$out/lib/"
