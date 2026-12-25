#!/bin/bash
# Usage: build-linux.sh SOURCE_DIR BUILD_DIR PACKAGE_DIR
# Builds nova_embed_ffi as a static library for this machine, or for NOVA_TARGET, and puts it into PACKAGE_DIR/NovaEngineFFI.artifactbundle.
# SwiftPM 6.2 and newer link that bundle as a binaryTarget, as they link the xcframework on macOS. build-xcframework.sh is its counterpart.
set -euo pipefail

SOURCE_DIR="$(cd "$1" && pwd)" BUILD_DIR="$(cd "$2" && pwd)" PACKAGE_DIR="$(cd "$3" && pwd)"
CARGO="${CARGO:-cargo}"
TARGET="${NOVA_TARGET:-$(uname -m)-unknown-linux-gnu}"
TARGET_DIR="${TELEGRAM_CARGO_CACHE_PATH:-$BUILD_DIR/cargo}/nova-engine"
BUNDLE="$PACKAGE_DIR/NovaEngineFFI.artifactbundle"

cd "$SOURCE_DIR"
COMMIT="$(git rev-parse --short=12 HEAD)"
if command -v rustup >/dev/null 2>&1; then
    rustup target add "$TARGET"
fi
NOVA_EMBED_COMMIT="$COMMIT" CARGO_TARGET_DIR="$TARGET_DIR" "$CARGO" build --package nova_embed_ffi --release --locked --target "$TARGET"

# Only nova_* stays visible. The memory limit counts in the library's own allocator, and beside another Rust library
# built by the same compiler that allocator and the standard library would clash with the other one's or serve both.
visible() { "${NM:-nm}" -g --defined-only "$1" 2>/dev/null | awk 'NF == 3 { print $3 }' | sort -u; }
mkdir -p "$BUNDLE/$TARGET" "$BUNDLE/include" "$BUILD_DIR/scoped"
visible "$TARGET_DIR/$TARGET/release/libnova_embed_ffi.a" | grep '^nova_' > "$BUILD_DIR/scoped/kept"
sed 's/^/--undefined=/' "$BUILD_DIR/scoped/kept" > "$BUILD_DIR/scoped/roots"
"${LD:-ld}" -r --gc-sections --force-group-allocation "@$BUILD_DIR/scoped/roots" "$TARGET_DIR/$TARGET/release/libnova_embed_ffi.a" -o "$BUILD_DIR/scoped/nova.o"
"${OBJCOPY:-objcopy}" --strip-unneeded --remove-section=.llvmbc --remove-section=.llvmcmd --keep-global-symbols="$BUILD_DIR/scoped/kept" "$BUILD_DIR/scoped/nova.o"
"${AR:-ar}" rcsD "$BUILD_DIR/scoped/libnova_embed_ffi.a" "$BUILD_DIR/scoped/nova.o"
visible "$BUILD_DIR/scoped/libnova_embed_ffi.a" | diff "$BUILD_DIR/scoped/kept" -
cp "$BUILD_DIR/scoped/libnova_embed_ffi.a" "$BUNDLE/$TARGET/"
cp nova_embed_ffi/include/nova_engine.h "$BUNDLE/include/"
cat > "$BUNDLE/include/module.modulemap" <<'MAP'
module NovaEngineFFI {
    header "nova_engine.h"
    link "m"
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
                "path": "$TARGET/libnova_embed_ffi.a",
                "supportedTriples": ["$TARGET"],
                "staticLibraryMetadata": { "headerPaths": ["include"], "moduleMapPath": "include/module.modulemap" }
            }]
        }
    }
}
JSON
{
    echo "nova commit: $COMMIT"
    echo "rustc: $(rustc --version)"
} > "$PACKAGE_DIR/BUILD_INFO"
(cd "$PACKAGE_DIR" && find NovaEngineFFI.artifactbundle -type f | LC_ALL=C sort | xargs sha256sum > manifest.sha256)
echo "NovaEngineFFI.artifactbundle (nova $COMMIT, $TARGET) written to $PACKAGE_DIR"
