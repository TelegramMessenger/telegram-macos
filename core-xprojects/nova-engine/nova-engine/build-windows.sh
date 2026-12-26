#!/bin/bash
set -euo pipefail
unset CDPATH

if [ $# -ne 3 ]; then
    echo "Usage: $0 SOURCE_DIR BUILD_DIR PACKAGE_DIR" >&2
    exit 1
fi
mkdir -p "$2" "$3"
SOURCE_DIR="$(cd "$1" && pwd)" BUILD_DIR="$(cd "$2" && pwd)" PACKAGE_DIR="$(cd "$3" && pwd)"
CARGO="${CARGO:-$(command -v cargo)}"
RUST_TOOLS="$(dirname "$CARGO")"
. "$(dirname "$0")/visual-studio.sh"
TARGET="${NOVA_TARGET:-$(windows_machine)-pc-windows-msvc}"
SWIFT_TRIPLE="${TARGET%%-*}-unknown-windows-msvc"
TARGET_DIR="${TELEGRAM_CARGO_CACHE_PATH:-$BUILD_DIR/cargo}/nova-engine"
BUNDLE="$PACKAGE_DIR/NovaEngineFFI.artifactbundle"

find_visual_studio "$TARGET"

cd "$SOURCE_DIR"
COMMIT="$(git rev-parse --short=12 HEAD)"
if [ -n "$(git status --porcelain -- nova_vm nova_embed nova_embed_ffi small_string wtf8 regress nova_vm_derive safe/embed Cargo.toml Cargo.lock)" ]; then
    COMMIT="$COMMIT-dirty"
fi
if [ -x "$RUST_TOOLS/rustup" ]; then
    "$RUST_TOOLS/rustup" target add "$TARGET"
fi
RUSTC_VERSION="$("$RUST_TOOLS/rustc" --version)"
PINNED="$(sed -n 's/^channel = "\(.*\)"$/\1/p' rust-toolchain.toml | tr -d '\r')"
if [ "$(echo "$RUSTC_VERSION" | cut -d' ' -f2)" != "$PINNED" ]; then
    echo "Nova is pinned to Rust $PINNED, but this is $RUSTC_VERSION" >&2
    exit 1
fi
NOVA_EMBED_COMMIT="$COMMIT" CARGO_TARGET_DIR="$TARGET_DIR" \
    "$CARGO" rustc --package nova_embed_ffi --lib --crate-type cdylib --release --locked --target "$TARGET"

BUILT="$TARGET_DIR/$TARGET/release"
mkdir -p "$BUILD_DIR/exports"
grep -oE '\bnova_[a-z0-9_]+\(' nova_embed_ffi/include/nova_engine.h | tr -d '(' | LC_ALL=C sort -u > "$BUILD_DIR/exports/declared"
"$VISUAL_CPP/dumpbin.exe" -nologo -exports "$(cygpath -w "$BUILT/nova_embed_ffi.dll")" | tr -d '\r' \
    | awk '$1 ~ /^[0-9]+$/ && $2 ~ /^[0-9A-F]+$/ && $3 ~ /^[0-9A-F]{8}$/ { print $4 }' | LC_ALL=C sort -u > "$BUILD_DIR/exports/exported"
if ! diff "$BUILD_DIR/exports/declared" "$BUILD_DIR/exports/exported"; then
    echo "nova_embed_ffi.dll must export exactly the functions of nova_engine.h (< declared, > exported)" >&2
    exit 1
fi

rm -rf "${BUNDLE:?}"
mkdir -p "$BUNDLE/$TARGET" "$BUNDLE/include"
cp "$BUILT/nova_embed_ffi.dll" "$BUNDLE/$TARGET/nova_embed_ffi.dll"
cp "$BUILT/nova_embed_ffi.dll.lib" "$BUNDLE/$TARGET/nova_embed_ffi.lib"
cp nova_embed_ffi/include/nova_engine.h "$BUNDLE/include/"
cat > "$BUNDLE/include/module.modulemap" <<'MAP'
module NovaEngineFFI {
    header "nova_engine.h"
    export *
}
MAP
cat > "$BUNDLE/info.json" <<JSON
{
    "schemaVersion": "1.0",
    "artifacts": {
        "NovaEngineFFI": {
            "type": "staticLibrary",
            "version": "$COMMIT",
            "variants": [{
                "path": "$TARGET/nova_embed_ffi.lib",
                "supportedTriples": ["$SWIFT_TRIPLE"],
                "staticLibraryMetadata": { "headerPaths": ["include"], "moduleMapPath": "include/module.modulemap" }
            }]
        },
        "nova_embed_ffi": {
            "type": "experimentalWindowsDLL",
            "version": "$COMMIT",
            "variants": [{
                "path": "$TARGET/nova_embed_ffi.dll",
                "supportedTriples": ["$SWIFT_TRIPLE"]
            }]
        }
    }
}
JSON
{
    echo "nova commit: $COMMIT"
    echo "rustc: $RUSTC_VERSION"
} > "$PACKAGE_DIR/BUILD_INFO"
(cd "$PACKAGE_DIR" && find NovaEngineFFI.artifactbundle -type f | LC_ALL=C sort | xargs sha256sum > manifest.sha256)
echo "NovaEngineFFI.artifactbundle (nova $COMMIT, $TARGET, $(wc -l < "$BUILD_DIR/exports/exported") functions) written to $PACKAGE_DIR"
