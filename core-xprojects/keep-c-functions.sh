#!/bin/bash
# Usage: keep-c-functions.sh INPUT OUTPUT PATTERN
# Copies a static Rust library for Linux and leaves only the C functions visible whose names match PATTERN.
# Each Rust library carries the standard library. Two of them in one program define the same names, more of them when
# the same compiler built both, and the linker refuses the second. Hidden names never meet, whatever the versions are.
set -euo pipefail

INPUT="$1" OUTPUT="$2" PATTERN="$3"
FOLDER="$(mktemp -d "$OUTPUT.XXXXXX")"
trap 'rm -rf "${FOLDER:?}"' EXIT

visible() { nm -g --defined-only "$1" 2>/dev/null | awk 'NF == 3 { print $3 }' | sort -u; }

visible "$INPUT" | grep -E "$PATTERN" > "$FOLDER/names" || { echo "no C function in $INPUT matches $PATTERN" >&2; exit 1; }
sed 's/^/--undefined=/' "$FOLDER/names" > "$FOLDER/roots"
ld -r --gc-sections --force-group-allocation "@$FOLDER/roots" "$INPUT" -o "$FOLDER/library.o"
objcopy --strip-unneeded --remove-section=.llvmbc --remove-section=.llvmcmd --keep-global-symbols="$FOLDER/names" "$FOLDER/library.o"
ar rcsD "$FOLDER/library.a" "$FOLDER/library.o"
visible "$FOLDER/library.a" | diff "$FOLDER/names" -
if nm -u "$FOLDER/library.a" | awk '{ print $NF }' | grep -E 'rust|^_R|^_ZN'; then
    echo "the library would take these Rust symbols from another one" >&2
    exit 1
fi
mv "$FOLDER/library.a" "$OUTPUT"
