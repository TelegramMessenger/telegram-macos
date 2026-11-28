#!/bin/bash
set -euo pipefail
app="$1"
out_dir="$2"
expected_archs="${3:-}"
root=$(cd "$(dirname "$0")/.." && pwd)
framework="$app/Contents/Frameworks/SharedCore.framework/Versions/A/SharedCore"
binaries=("$app/Contents/MacOS/Telegram" "$app/Contents/PlugIns/TelegramShare.appex/Contents/MacOS/TelegramShare")
private_libraries=(
    "$root/core-xprojects/libwebp/build/libwebp/lib/libwebp.a"
    "$root/core-xprojects/libwebp/build/libwebp/lib/libwebpdecoder.a"
    "$root/core-xprojects/libwebp/build/libwebp/lib/libwebpdemux.a"
    "$root/core-xprojects/libwebp/build/libwebp/lib/libsharpyuv.a"
)

fail() {
    echo "SharedCore exports: $*" >&2
    exit 1
}

archs_of() {
    local archs
    archs=$(lipo -archs "$1") || fail "cannot read the architectures of $1"
    [ -n "$archs" ] || fail "no architectures in $1"
    echo "$archs" | tr ' ' '\n' | sort | tr '\n' ' ' | sed 's/ $//'
}

exports_of() {
    dyld_info -exports "$1" > "$tmp/dyld_info" || fail "dyld_info -exports failed on $1"
    awk '$1 ~ /^0x/ { print $2 }' "$tmp/dyld_info" | sed 's/+0x[0-9a-fA-F]*$//' | sort -u
}

imports_of() {
    dyld_info -imports "$1" > "$tmp/dyld_info" || fail "dyld_info -imports failed on $1"
    awk -v from="$2" 'index($0, "(from " from ")") { for (i = 1; i <= NF; i++) if ($i ~ /^_/) { print $i; break } }' "$tmp/dyld_info" | sed 's/+0x[0-9a-fA-F]*$//' | sort -u
}

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
archs=$(archs_of "$framework")
for binary in "${binaries[@]}"; do
    [ "$(archs_of "$binary")" = "$archs" ] || fail "$binary has architectures $(archs_of "$binary"), SharedCore has $archs"
done
if [ -n "$expected_archs" ]; then
    expected=$(echo "$expected_archs" | tr ' ' '\n' | sort | tr '\n' ' ' | sed 's/ $//')
    [ "$archs" = "$expected" ] || fail "SharedCore has architectures $archs, expected $expected"
fi
for library in "${private_libraries[@]}"; do
    [ -f "$library" ] || fail "missing $library"
done
mkdir -p "$out_dir"
for arch in $archs; do
    lipo -thin "$arch" "$framework" -output "$tmp/framework" || fail "lipo failed on $framework"
    exports_of "$tmp/framework" > "$tmp/exports"
    [ -s "$tmp/exports" ] || fail "SharedCore ($arch) exports nothing"
    : > "$tmp/imports"
    for binary in "${binaries[@]}"; do
        lipo -thin "$arch" "$binary" -output "$tmp/binary" || fail "lipo failed on $binary"
        imports_of "$tmp/binary" SharedCore >> "$tmp/imports"
        imports_of "$tmp/binary" "<weak-def-coalesce>" >> "$tmp/imports"
    done
    sort -u -o "$tmp/imports" "$tmp/imports"
    [ -s "$tmp/imports" ] || fail "Telegram and TelegramShare ($arch) import nothing from SharedCore"
    : > "$tmp/private"
    for library in "${private_libraries[@]}"; do
        nm -gUj -arch "$arch" "$library" > "$tmp/nm" 2> "$tmp/nm-errors" || fail "nm failed on $library ($arch): $(head -3 "$tmp/nm-errors")"
        grep '^_' "$tmp/nm" >> "$tmp/private" || fail "$library ($arch) defines no global symbols"
    done
    sort -u -o "$tmp/private" "$tmp/private"
    cp "$tmp/exports" "$out_dir/sharedcore-full-exports-$arch.txt"
    comm -12 "$tmp/exports" "$tmp/imports" | comm -23 - "$tmp/private" > "$out_dir/sharedcore-exports-$arch.txt"
    [ -s "$out_dir/sharedcore-exports-$arch.txt" ] || fail "empty export list for $arch"
    echo "SharedCore exports ($arch): $(wc -l < "$out_dir/sharedcore-exports-$arch.txt" | tr -d ' ') of $(wc -l < "$tmp/exports" | tr -d ' ')"
done
