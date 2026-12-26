#!/bin/bash
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
libraries=(
    "$root/core-xprojects/openssl/build/openssl/lib/libssl.a"
    "$root/core-xprojects/openssl/build/openssl/lib/libcrypto.a"
    "$root/core-xprojects/Mozjpeg/build/libjpeg.a"
)

fail() {
    echo "SharedCore libraries: $*" >&2
    exit 1
}

[ "$#" -gt 0 ] || fail "usage: $0 <Mach-O or dSYM DWARF file>..."
for library in "${libraries[@]}"; do
    [ -f "$library" ] || fail "missing $library"
done
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

library_symbols() {
    local arch="$1"
    if [ ! -s "$tmp/libraries-$arch" ]; then
        : > "$tmp/libraries-$arch.part"
        for library in "${libraries[@]}"; do
            nm -gUj -arch "$arch" "$library" > "$tmp/libraries-nm-$arch" 2> "$tmp/libraries-nm-errors-$arch" || fail "nm failed on $library ($arch): $(head -3 "$tmp/libraries-nm-errors-$arch")"
            grep '^_' "$tmp/libraries-nm-$arch" >> "$tmp/libraries-$arch.part" || fail "$library ($arch) defines no global symbols"
        done
        LC_ALL=C sort -u "$tmp/libraries-$arch.part" > "$tmp/libraries-$arch"
    fi
}

check_slice() {
    local file="$1" arch="$2" out="$3"
    # sort -u below orders the symbols for comm. Skip the first sort in nm.
    nm -Ujp -arch "$arch" "$file" > "$out.nm" 2> "$out.errors" || fail "nm failed on $file ($arch): $(head -3 "$out.errors")"
    grep -q '^_' "$out.nm" || fail "nm found no defined symbols in $file ($arch); it is stripped or unreadable"
    LC_ALL=C sort -u "$out.nm" | LC_ALL=C comm -12 - "$tmp/libraries-$arch" > "$out.copied"
    if [ -s "$out.copied" ]; then
        echo "SharedCore libraries ($arch): $(basename "$file") defines $(wc -l < "$out.copied" | tr -d ' ') OpenSSL or libjpeg symbols of its own; add the entry points it calls to packages/SharedCore/Sources/SharedCoreExports:" >&2
        head -20 "$out.copied" >&2
        exit 1
    fi
}

jobs_started=()
index=0
for file in "$@"; do
    [ -f "$file" ] || fail "missing $file"
    archs=$(lipo -archs "$file") || fail "cannot read the architectures of $file"
    [ -n "$archs" ] || fail "no architectures in $file"
    for arch in $archs; do
        library_symbols "$arch"
        index=$((index + 1))
        check_slice "$file" "$arch" "$tmp/slice-$index" &
        jobs_started+=("$!")
    done
done
status=0
for job in "${jobs_started[@]}"; do
    wait "$job" || status=1
done
[ "$status" = 0 ] || exit 1
echo "SharedCore libraries: no local OpenSSL or libjpeg in $*"
