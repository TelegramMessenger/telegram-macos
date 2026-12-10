#!/bin/sh

set -e
set -x

SRC_DIR="$1"
BUILD_DIR=$(echo "$(cd "$(dirname "$3")"; pwd -P)/$(basename "$3")")
SOURCE_DIR="${BUILD_DIR}source"

pushd "$BUILD_DIR"

BUILD_ROOT="build"
CONFIGURE_ARGS="--disable-examples
                --disable-unit-tests
                --disable-tools
                --disable-docs
                --enable-vp8
                --enable-vp9
                --enable-webm-io
                --size-limit=8192x8192"

DIST_DIR="_dist"
FRAMEWORK_DIR="build/libvpx"
HEADER_DIR="${FRAMEWORK_DIR}/include/vpx"
LIBVPX_SOURCE_DIR="$SOURCE_DIR"
DEPLOYMENT_TARGET="${MACOSX_DEPLOYMENT_TARGET:-10.13}"
ORIG_PWD="$(pwd)"

build_target() {
  ARCH=$1
  if [ "$1" = "arm64" ]; then
    local target="arm64-darwin20-gcc"
  elif [ "$1" = "x86_64" ]; then
    local target="x86_64-darwin20-gcc"
  else
    echo "Unsupported architecture $1"
    exit 1
  fi

  local old_pwd="$(pwd)"
  mkdir "${ARCH}"
  cd "${ARCH}"
  cp -R "${LIBVPX_SOURCE_DIR}"/* ./
  ./configure --target="${target}" \
    --extra-cflags="-mmacosx-version-min=${DEPLOYMENT_TARGET}" \
    ${CONFIGURE_ARGS} ${EXTRA_CONFIGURE_ARGS}

  export DIST_DIR
  make -j"$(sysctl -n hw.logicalcpu)" dist
  cd "${old_pwd}"
}

build_framework() {
  local lib_list=""
  local targets=$ARCHS
  local target=""
  local target_dist_dir=""

  rm -rf "${BUILD_ROOT}" "${FRAMEWORK_DIR}"
  mkdir -p "${BUILD_ROOT}"
  mkdir -p "${HEADER_DIR}"

  cd "${BUILD_ROOT}"

  for target in ${targets}; do
    build_target "${target}"
    target_dist_dir="${BUILD_ROOT}/${target}/${DIST_DIR}"
    lib_list="${lib_list} ${target_dist_dir}/lib/libvpx.a"
  done

  cd "${ORIG_PWD}"

  cp -p "${target_dist_dir}"/include/vpx/* "${HEADER_DIR}"

  mkdir "${FRAMEWORK_DIR}/lib"
  lipo -create ${lib_list} -output "${FRAMEWORK_DIR}/lib/libvpx.a"
}

build_framework "${TARGETS}"

popd
