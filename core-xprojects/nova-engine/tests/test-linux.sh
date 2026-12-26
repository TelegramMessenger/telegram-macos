#!/bin/bash
# Usage: test-linux.sh SOURCE_DIR PACKAGE_DIR
# Runs the C test of Nova and the tests of its limits against the bundle that build-linux.sh wrote, beside a second Rust library, and then from Swift.
set -euo pipefail
unset CDPATH

TESTS="$(cd "$(dirname "$0")" && pwd)" SOURCE_DIR="$(cd "$1" && pwd)" PACKAGE_DIR="$(cd "$2" && pwd)"
BUNDLE="$PACKAGE_DIR/NovaEngineFFI.artifactbundle"
LIBRARY="$BUNDLE/$(uname -m)-unknown-linux-gnu/libnova_embed_ffi.a"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
FLAGS=(-std=c11 -Wall -Wextra -Werror -pedantic -fsanitize=address,undefined -g -I "$BUNDLE/include")
SYSTEM=(-lgcc_s -lm -lpthread -ldl)

(cd "$PACKAGE_DIR" && sha256sum --quiet -c manifest.sha256)
(cd "$SOURCE_DIR" && rustc --edition 2024 -O "$TESTS/beside.rs" -o "$WORK/libbeside.a")
"${CC:-cc}" "${FLAGS[@]}" "$SOURCE_DIR/nova_embed_ffi/tests/c_api.c" "$LIBRARY" "${SYSTEM[@]}" -o "$WORK/c_api"
"$WORK/c_api"
"${CC:-cc}" "${FLAGS[@]}" "$TESTS/limits.c" "$LIBRARY" "$WORK/libbeside.a" "${SYSTEM[@]}" -o "$WORK/limits"
"$WORK/limits"
"${CC:-cc}" "${FLAGS[@]}" "$TESTS/limits.c" "$WORK/libbeside.a" "$LIBRARY" "${SYSTEM[@]}" -o "$WORK/limits-other-order"
"$WORK/limits-other-order"
cp -R "$TESTS/swift" "$WORK/swift"
cp -R "$BUNDLE" "$WORK/swift/"
swift run --package-path "$WORK/swift" SwiftTest
