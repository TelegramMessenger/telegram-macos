#!/bin/sh

set -e

SOURCE_DIR="$1"
BUILD_DIR="$2"

if [ -z "$SOURCE_DIR" ] || [ -z "$BUILD_DIR" ]; then
    echo "Usage: $0 SOURCE_DIR BUILD_DIR"
    exit 1
fi

MESON_OPTIONS="--buildtype=release --default-library=static -Denable_tools=false -Denable_tests=false"

mkdir -p "$BUILD_DIR"

mkdir -p "$BUILD_DIR/arm64"
pushd "$BUILD_DIR/arm64"
meson setup "$SOURCE_DIR" --cross-file="$PWD/../../dav1d-arm64.meson" $MESON_OPTIONS
ninja
popd

mkdir -p "$BUILD_DIR/x86_64"
pushd "$BUILD_DIR/x86_64"
meson setup "$SOURCE_DIR" --cross-file="$PWD/../../dav1d-x86_64.meson" $MESON_OPTIONS
ninja
popd

mkdir -p "$BUILD_DIR/dav1d/lib"
lipo -create \
    "$BUILD_DIR/arm64/src/libdav1d.a" \
    "$BUILD_DIR/x86_64/src/libdav1d.a" \
    -output "$BUILD_DIR/dav1d/lib/libdav1d.a"

mkdir -p "$BUILD_DIR/dav1d/include"
cp -R "$SOURCE_DIR/include/dav1d" "$BUILD_DIR/dav1d/include/"
if [ -f "$BUILD_DIR/arm64/include/dav1d/version.h" ]; then
    cp "$BUILD_DIR/arm64/include/dav1d/version.h" "$BUILD_DIR/dav1d/include/dav1d/version.h"
fi
