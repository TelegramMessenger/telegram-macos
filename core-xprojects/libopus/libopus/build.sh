set -e
set -x

BUILD_DIR=$(echo "$(cd "$(dirname "$3")"; pwd -P)/$(basename "$3")")
REPOSITORY_ROOT="$(cd "$(dirname "$0")/../../.." && pwd)"

OPUS_VERSION="1.6.1"
SOURCE_ARCHIVE="$REPOSITORY_ROOT/submodules/telegram-ios/third-party/opus/opus-$OPUS_VERSION.tar.gz"
SOURCE_ARCHIVE_SHA256="6ffcb593207be92584df15b32466ed64bbec99109f007c82205f0194572411a1"

if [ "$(shasum -a 256 "$SOURCE_ARCHIVE" | cut -d' ' -f1)" != "$SOURCE_ARCHIVE_SHA256" ]; then
  echo "error: $SOURCE_ARCHIVE does not match the pinned sha256" >&2
  exit 1
fi

cd $BUILD_DIR

rm -rf build || true
mkdir build

OUT_DIR="${BUILD_DIR}build"
mkdir -p $OUT_DIR

SOURCE_DIR="$OUT_DIR/opus-$OPUS_VERSION"
rm -rf "$SOURCE_DIR"
tar -xzf "$SOURCE_ARCHIVE" --directory "$OUT_DIR"

SDKROOT="$(xcrun --sdk macosx --show-sdk-path)"
DEPLOYMENT_TARGET=$MACOSX_DEPLOYMENT_TARGET

DEVROOT=`xcode-select --print-path`/Toolchains/XcodeDefault.xctoolchain
export PATH="${DEVROOT}/usr/bin:${PATH}"

LIBLIST=""
for ARCH in $ARCHS
do
  if [[ "${ARCH}" == "arm64" ]]; then
    HOST="arm-apple-darwin20"
  else
    HOST="x86_64-apple-darwin"
  fi

  cd "$SOURCE_DIR"

  ROOTDIR=$OUT_DIR/$ARCH
  mkdir -p "${ROOTDIR}"

  CFLAGS="-arch ${ARCH} -pipe -isysroot ${SDKROOT} -Os -DNDEBUG -DUSE_WEIGHTS_FILE"
  CFLAGS+=" -mmacosx-version-min=$DEPLOYMENT_TARGET ${EXTRA_CFLAGS}"

  ./configure --host=${HOST} \
            --build=$(./config.guess) \
            --disable-shared \
            --enable-static \
            --with-pic \
            --disable-doc \
            --disable-extra-programs \
            --disable-asm \
            --enable-intrinsics \
            --enable-dred \
            CFLAGS="${CFLAGS}" \
            LDFLAGS="-arch ${ARCH} -isysroot ${SDKROOT} -mmacosx-version-min=$DEPLOYMENT_TARGET"

  make -j"$(sysctl -n hw.ncpu)"

  mv "${SOURCE_DIR}/.libs/libopus.a" ${ROOTDIR}/libopus.a

  LIBLIST+=" ${ROOTDIR}/libopus.a"

  make distclean

done

mkdir -p ${OUT_DIR}/libopus/lib
mkdir -p ${OUT_DIR}/libopus/include/opus

cp -a ${SOURCE_DIR}/include/ ${OUT_DIR}/libopus/include/opus
mkdir -p ${OUT_DIR}/libopus/webrtc/third_party/opus/src/include
cp -a ${SOURCE_DIR}/include/ ${OUT_DIR}/libopus/webrtc/third_party/opus/src/include
lipo -create ${LIBLIST} -output ${OUT_DIR}/libopus/lib/libopus.a
