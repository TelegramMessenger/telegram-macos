#!/bin/bash

set -e
set -x

SRC_DIR="$1"
BUILD_DIR=$(echo "$(cd "$(dirname "$3")"; pwd -P)/$(basename "$3")")

WEBP_VERSION="1.6.0"
SOURCE_ARCHIVE="$SRC_DIR/libwebp-${WEBP_VERSION}.tar.gz"
SOURCE_ARCHIVE_SHA256="e4ab7009bf0629fd11982d4c2aa83964cf244cffba7347ecd39019a9e38c4564"

if [ "$(shasum -a 256 "$SOURCE_ARCHIVE" | cut -d' ' -f1)" != "$SOURCE_ARCHIVE_SHA256" ]; then
  echo "error: $SOURCE_ARCHIVE does not match the pinned sha256" >&2
  exit 1
fi

rm -rf build || true
mkdir build

OUT_DIR="${BUILD_DIR}build"
mkdir -p "$OUT_DIR"

SOURCE_DIR="$OUT_DIR/libwebp-${WEBP_VERSION}"
rm -rf "$SOURCE_DIR"
tar -xzf "$SOURCE_ARCHIVE" --directory "$OUT_DIR"

COMMON_ARGS="-DWEBP_LINK_STATIC=1 -DWEBP_BUILD_CWEBP=0 -DWEBP_BUILD_DWEBP=0 -DWEBP_BUILD_IMG2WEBP=0 -DWEBP_BUILD_ANIM_UTILS=0 -DWEBP_BUILD_GIF2WEBP=0 -DWEBP_BUILD_VWEBP=0 -DWEBP_BUILD_WEBPINFO=0 -DWEBP_BUILD_LIBWEBPMUX=0 -DWEBP_BUILD_WEBPMUX=0 -DWEBP_BUILD_EXTRAS=0"

MACOS_SYSROOT=($SDK_DIR)
DEPLOYMENT_TARGET="${MACOSX_DEPLOYMENT_TARGET:-10.13}"

cd "$OUT_DIR"
mkdir libwebp

for ARCH in $ARCHS
do
  export CFLAGS="-Wall -arch $ARCH -mmacosx-version-min=$DEPLOYMENT_TARGET -funwind-tables"

  mkdir "$ARCH"
  cd "$ARCH"

  ROOTDIR=$OUT_DIR/$ARCH

  touch toolchain.cmake
  echo "set(CMAKE_SYSTEM_NAME Darwin)" >> toolchain.cmake
  if [ "$ARCH" = "arm64" ]; then
    echo "set(CMAKE_SYSTEM_PROCESSOR aarch64)" >> toolchain.cmake
  else
    echo "set(CMAKE_SYSTEM_PROCESSOR AMD64)" >> toolchain.cmake
  fi
  echo "set(CMAKE_C_COMPILER $(xcode-select -p)/Toolchains/XcodeDefault.xctoolchain/usr/bin/clang)" >> toolchain.cmake

  cmake -G"Unix Makefiles" -DCMAKE_TOOLCHAIN_FILE=toolchain.cmake -DCMAKE_OSX_SYSROOT="${MACOS_SYSROOT[0]}" -DCMAKE_OSX_DEPLOYMENT_TARGET="$DEPLOYMENT_TARGET" $COMMON_ARGS "../libwebp-${WEBP_VERSION}"
  make -j"$(sysctl -n hw.logicalcpu)"

  cd ..

  LIBLIST+=" ${ROOTDIR}/libwebp.a"
  DECLIBLIST+=" ${ROOTDIR}/libwebpdecoder.a"
  SHARPLIBLIST+=" ${ROOTDIR}/libsharpyuv.a"
  DEMUXLIBLIST+=" ${ROOTDIR}/libwebpdemux.a"
done

mkdir -p "${OUT_DIR}/libwebp/lib"
mkdir -p "${OUT_DIR}/libwebp/include"

cp -a "${SOURCE_DIR}/src/webp/decode.h" "${SOURCE_DIR}/src/webp/encode.h" "${SOURCE_DIR}/src/webp/types.h" "${OUT_DIR}/libwebp/include/"
lipo -create ${LIBLIST} -output "${OUT_DIR}/libwebp/lib/libwebp.a"

cp -a "${SOURCE_DIR}/src/webp/decode.h" "${SOURCE_DIR}/src/webp/types.h" "${OUT_DIR}/libwebp/include/"
lipo -create ${DECLIBLIST} -output "${OUT_DIR}/libwebp/lib/libwebpdecoder.a"

cp -a "${SOURCE_DIR}/src/webp/types.h" "${SOURCE_DIR}/src/webp/mux.h" "${SOURCE_DIR}/src/webp/mux_types.h" "${OUT_DIR}/libwebp/include/"
lipo -create ${SHARPLIBLIST} -output "${OUT_DIR}/libwebp/lib/libsharpyuv.a"

cp -a "${SOURCE_DIR}/src/webp/decode.h" "${SOURCE_DIR}/src/webp/types.h" "${SOURCE_DIR}/src/webp/mux_types.h" "${SOURCE_DIR}/src/webp/demux.h" "${OUT_DIR}/libwebp/include/"
lipo -create ${DEMUXLIBLIST} -output "${OUT_DIR}/libwebp/lib/libwebpdemux.a"
