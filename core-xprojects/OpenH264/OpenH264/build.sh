#!/bin/bash

set -e
set -x

SOURCE_DIR=$1

ROOT_DIR=$(echo "$(cd "$(dirname "$3")"; pwd -P)/$(basename "$3")")
BUILD_DIR="${ROOT_DIR}build"
OPENH264_SRC="${ROOT_DIR}source"

mkdir -p "${BUILD_DIR}"

if [ ! -d "${BUILD_DIR}/openh264" ]; then
    cp -R "${OPENH264_SRC}" "${BUILD_DIR}/openh264"
fi

USED_PREFIX=${BUILD_DIR}/output
mkdir -p "${USED_PREFIX}/lib"
mkdir -p "${USED_PREFIX}/include"

DEPLOYMENT_TARGET="${MACOSX_DEPLOYMENT_TARGET:-10.13}"
CORE_COUNT=$(sysctl -n hw.logicalcpu)

buildOneArch() {
    arch=$1
    folder=${BUILD_DIR}/${arch}

    make -C "${BUILD_DIR}/openh264" clean

    export CFLAGS="-arch ${arch} -mmacosx-version-min=${DEPLOYMENT_TARGET}"
    export CXXFLAGS="-arch ${arch} -mmacosx-version-min=${DEPLOYMENT_TARGET}"
    export LDFLAGS="-arch ${arch} -mmacosx-version-min=${DEPLOYMENT_TARGET}"

    make -C "${BUILD_DIR}/openh264" -j"${CORE_COUNT}" ARCH="${arch}" PREFIX="${folder}" install-static

    mkdir -p "${folder}/include"
    mv "${folder}/lib/libopenh264.a" "${folder}/libopenh264.a"
}

if [ -z "${ARCHS:-}" ]; then
    ARCHS="arm64 x86_64"
fi

FIRST_ARCH=""
ARCH_LIBS=()
for ARCH in $ARCHS
do
    if [ -z "$FIRST_ARCH" ]; then
        FIRST_ARCH="$ARCH"
    fi
    buildOneArch "$ARCH"
    ARCH_LIBS+=("${BUILD_DIR}/${ARCH}/libopenh264.a")
done

cp -R "${BUILD_DIR}/${FIRST_ARCH}/include" "${USED_PREFIX}/include"

mkdir -p "${USED_PREFIX}/lib"
lipo -create "${ARCH_LIBS[@]}" -output "${USED_PREFIX}/lib/libopenh264.a"
