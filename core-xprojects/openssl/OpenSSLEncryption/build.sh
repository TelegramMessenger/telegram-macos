#!/bin/bash

set -x
set -e

SRC_DIR="$1"
BUILD_DIR=$(echo "$(cd "$(dirname "$3")"; pwd -P)/$(basename "$3")")

OPENSSL_VERSION="3.5.10"
SOURCE_ARCHIVE="${BUILD_DIR}openssl-${OPENSSL_VERSION}.tar.gz"
SOURCE_ARCHIVE_SHA256="809c73022dfbda5dc7c6c6908cb838d59cbbace61c02f4e6b5cbf0b3c456ca03"

if [ "$(shasum -a 256 "$SOURCE_ARCHIVE" | cut -d' ' -f1)" != "$SOURCE_ARCHIVE_SHA256" ]; then
  echo "error: $SOURCE_ARCHIVE does not match the pinned sha256" >&2
  exit 1
fi

cd "$BUILD_DIR"

rm -rf build || true
mkdir build

OUT_DIR="${BUILD_DIR}build"
NAME="openssl-${OPENSSL_VERSION}"
tar -xzf "$SOURCE_ARCHIVE" -C "$OUT_DIR"
SOURCE_DIR="$OUT_DIR/${NAME}"

SDKROOT="$(xcrun --sdk macosx --show-sdk-path)"
DEPLOYMENT_TARGET="${MACOSX_DEPLOYMENT_TARGET:-10.13}"
CORE_COUNT="$(sysctl -n hw.logicalcpu)"

build_for ()
{
  local PLATFORM="$1"
  local ARCH="$2"
  local ARCH_BUILD="${OUT_DIR}/work-${ARCH}"
  local ARCH_STAGE="${OUT_DIR}/stage-${ARCH}"

  rm -rf "$ARCH_BUILD" "$ARCH_STAGE"
  mkdir -p "$ARCH_BUILD" "$ARCH_STAGE"

  pushd "$ARCH_BUILD"
  "$SOURCE_DIR/Configure" "$PLATFORM" \
    -isysroot "$SDKROOT" \
    -mmacosx-version-min="$DEPLOYMENT_TARGET" \
    no-shared \
    no-module \
    no-tests \
    no-apps \
    no-docs \
    no-autoload-config \
    --prefix=/var/empty/openssl \
    --openssldir=/var/empty/openssl || exit 1

  make -j"$CORE_COUNT" build_libs || exit 2
  make DESTDIR="$ARCH_STAGE" install_dev || exit 3
  popd
}

LIBSSLA=""
LIBCRYPTO=""
FIRST_ARCH=""
for ARCH in $ARCHS
do
  if [ -z "$FIRST_ARCH" ]; then
    FIRST_ARCH="$ARCH"
  fi
  build_for "darwin64-${ARCH}-cc" "$ARCH"
  mkdir -p "${OUT_DIR}/${ARCH}"
  cp "${OUT_DIR}/stage-${ARCH}/var/empty/openssl/lib/libssl.a" "${OUT_DIR}/${ARCH}/libssl.a"
  cp "${OUT_DIR}/stage-${ARCH}/var/empty/openssl/lib/libcrypto.a" "${OUT_DIR}/${ARCH}/libcrypto.a"
  LIBSSLA="$LIBSSLA ${OUT_DIR}/${ARCH}/libssl.a"
  LIBCRYPTO="$LIBCRYPTO ${OUT_DIR}/${ARCH}/libcrypto.a"
done

mkdir -p "${OUT_DIR}/openssl/lib"
cp -R "${OUT_DIR}/stage-${FIRST_ARCH}/var/empty/openssl/include" "${OUT_DIR}/openssl/include"

ARCH_COUNT=( $ARCHS )
ARCH_COUNT=${#ARCH_COUNT[@]}
if [[ $ARCH_COUNT -gt 1 ]] ; then
  lipo -create -output "${OUT_DIR}/openssl/lib/libssl.a" $LIBSSLA
  lipo -create -output "${OUT_DIR}/openssl/lib/libcrypto.a" $LIBCRYPTO
else
  cp "${OUT_DIR}/${FIRST_ARCH}/libssl.a" "${OUT_DIR}/openssl/lib/libssl.a"
  cp "${OUT_DIR}/${FIRST_ARCH}/libcrypto.a" "${OUT_DIR}/openssl/lib/libcrypto.a"
fi
