#!/bin/bash
set -euo pipefail
app="$1"
list_dir="$2"
dsym_dir="$3"
expected_archs="${4:-}"
framework="$app/Contents/Frameworks/SharedCore.framework/Versions/A/SharedCore"
binaries=("$app/Contents/MacOS/Telegram" "$app/Contents/PlugIns/TelegramShare.appex/Contents/MacOS/TelegramShare")
symbol_files=("$dsym_dir/Telegram.app.dSYM/Contents/Resources/DWARF/Telegram" "$dsym_dir/TelegramShare.appex.dSYM/Contents/Resources/DWARF/TelegramShare")

fail() {
    echo "SharedCore check: $*" >&2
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

uuid_of() {
    local uuid
    uuid=$(dwarfdump --uuid --arch "$2" "$1" 2> /dev/null | awk '$1 == "UUID:" { print $2 }') || fail "dwarfdump failed on $1 ($2)"
    [ "$(echo "$uuid" | grep -c .)" = 1 ] || fail "expected one $2 UUID in $1, found '$uuid'"
    echo "$uuid"
}

[ -f "$framework" ] || fail "missing $framework"
for file in "${symbol_files[@]}"; do
    [ -f "$file" ] || fail "missing $file"
done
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
listed=$(ls "$list_dir" | sed -n 's/^sharedcore-exports-\(.*\)\.txt$/\1/p' | sort | tr '\n' ' ' | sed 's/ $//')
[ "$listed" = "$archs" ] || fail "export lists for '$listed', SharedCore has $archs"
status=0
for arch in $archs; do
    list="$list_dir/sharedcore-exports-$arch.txt"
    full="$list_dir/sharedcore-full-exports-$arch.txt"
    [ -s "$list" ] || fail "missing or empty $list"
    [ -s "$full" ] || fail "missing or empty $full"
    lipo -thin "$arch" "$framework" -output "$tmp/framework" || fail "lipo failed on $framework"
    exports_of "$tmp/framework" > "$tmp/exports"
    [ -s "$tmp/exports" ] || fail "SharedCore ($arch) exports nothing"
    if [ "${SHAREDCORE_UNRELINKED:-0}" != 1 ] && ! cmp -s "$tmp/exports" "$list"; then
        echo "SharedCore check ($arch): the framework exports $(wc -l < "$tmp/exports" | tr -d ' ') symbols, the list has $(wc -l < "$list" | tr -d ' ')" >&2
        status=1
    fi
    for binary in "${binaries[@]}"; do
        lipo -thin "$arch" "$binary" -output "$tmp/binary" || fail "lipo failed on $binary"
        imports_of "$tmp/binary" SharedCore > "$tmp/imports"
        imports_of "$tmp/binary" "<weak-def-coalesce>" | comm -12 - "$full" >> "$tmp/imports"
        sort -u -o "$tmp/imports" "$tmp/imports"
        if [ "$(basename "$binary")" = "Telegram" ] && [ ! -s "$tmp/imports" ]; then
            fail "Telegram ($arch) imports nothing from SharedCore"
        fi
        comm -23 "$tmp/imports" "$tmp/exports" > "$tmp/missing"
        if [ -s "$tmp/missing" ]; then
            echo "SharedCore check ($arch): $(basename "$binary") imports $(wc -l < "$tmp/missing" | tr -d ' ') symbols SharedCore does not export:" >&2
            head -20 "$tmp/missing" >&2
            status=1
        fi
    done
    for i in "${!binaries[@]}"; do
        binary_uuid=$(uuid_of "${binaries[$i]}" "$arch")
        symbols_uuid=$(uuid_of "${symbol_files[$i]}" "$arch")
        if [ "$binary_uuid" != "$symbols_uuid" ]; then
            echo "SharedCore check ($arch): ${symbol_files[$i]} has UUID $symbols_uuid, $(basename "${binaries[$i]}") has $binary_uuid" >&2
            status=1
        fi
    done
done
[ "$status" = 0 ] || exit 1
bash "$(dirname "$0")/sharedcore-local-libraries.sh" "${symbol_files[@]}" || fail "the OpenSSL and libjpeg check failed on the dSYMs"
echo "SharedCore check: every import is exported, the export list was applied and OpenSSL and libjpeg live only in SharedCore ($archs)"
