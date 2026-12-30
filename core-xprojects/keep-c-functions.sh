#!/bin/bash
# Usage: keep-c-functions.sh INPUT OUTPUT PATTERN
# Copies a static Rust library for Linux and leaves only the C functions visible whose names match PATTERN.
# Each Rust library carries the standard library. Two of them in one program define the same names, more of them when
# the same compiler built both, and the linker refuses the second. Hidden names never meet, whatever the versions are.
set -euo pipefail

INPUT="$1" OUTPUT="$2" PATTERN="$3"
FOLDER="$(mktemp -d "$OUTPUT.XXXXXX")"
trap 'rm -rf "${FOLDER:?}"' EXIT

visible() { llvm-nm-18 -g --defined-only "$1" | awk 'NF == 3 { print $3 }' | sort -u; }

visible "$INPUT" | grep -E "$PATTERN" > "$FOLDER/names" || { echo "no C function in $INPUT matches $PATTERN" >&2; exit 1; }
sed 's/^/--undefined=/' "$FOLDER/names" > "$FOLDER/roots"
ld.lld-18 -r "@$FOLDER/roots" "$INPUT" -o "$FOLDER/library.o"
llvm-objcopy-18 --strip-unneeded --remove-section=.group --remove-section=.llvmbc --remove-section=.llvmcmd --keep-global-symbols="$FOLDER/names" "$FOLDER/library.o"
elfedit --output-osabi=Linux "$FOLDER/library.o"
llvm-ar-18 rcsD "$FOLDER/library.a" "$FOLDER/library.o"
visible "$FOLDER/library.a" | diff "$FOLDER/names" -
undefined=$(llvm-nm-18 -u "$FOLDER/library.a")
if awk '{ print $NF }' <<< "$undefined" | grep -E 'rust|^_R|^_ZN'; then
    echo "the library would take these Rust symbols from another one" >&2
    exit 1
fi
tables() { llvm-readelf-18 -S -W "$1" | grep -c -F "] $2"; }
for table in .eh_frame .gcc_except_table; do
    if [ "$(tables "$INPUT" "$table")" != 0 ] && [ "$(tables "$FOLDER/library.a" "$table")" = 0 ]; then
        echo "the library lost $table, a panic in it would not be caught" >&2
        exit 1
    fi
done
mv "$FOLDER/library.a" "$OUTPUT"
