#/bin/sh

set -x
set -e

SOURCE_DIR="$1"

OPENSSL_DIR="$2"
JPEG_DIR="$3"
OPUS_DIR="$4"
FFMPEG_DIR="$5"
LIBVPX_DIR="$6"
OPENH264_DIR="$7"

BUILD_DIR="${PROJECT_DIR}/build/"

REPOSITORY_ROOT="$(cd "$(dirname "$0")/../../.." && pwd)"
REPOSITORY_ROOT_PHYSICAL="$(cd "$REPOSITORY_ROOT" && pwd -P)"
PATH_PREFIX_MAP="-fmacro-prefix-map=$REPOSITORY_ROOT=telegrammacos -fmacro-prefix-map=$REPOSITORY_ROOT_PHYSICAL=telegrammacos -fmacro-prefix-map=$HOME=~"

rm -rf $BUILD_DIR || true
mkdir -p $BUILD_DIR || true


git -C "$SOURCE_DIR" ls-files -z | rsync -a -0 --files-from=- "$SOURCE_DIR" "$BUILD_DIR"

python3 - "${BUILD_DIR}src/third_party/sframe/src/src/crypto_openssl11.cpp" <<'PY'
from pathlib import Path
import sys

path = Path(sys.argv[1])
text = path.read_text()
old = """    if (FIPS_mode() != 0 && key_size < fips_min_hmac_key_len) {
      HMAC_CTX_set_flags(ctx.get(), EVP_MD_CTX_FLAG_NON_FIPS_ALLOW);
    }"""
new = """#if OPENSSL_VERSION_NUMBER < 0x30000000L
    if (FIPS_mode() != 0 && key_size < fips_min_hmac_key_len) {
      HMAC_CTX_set_flags(ctx.get(), EVP_MD_CTX_FLAG_NON_FIPS_ALLOW);
    }
#endif"""
if new in text:
    pass
elif old in text:
    path.write_text(text.replace(old, new, 1))
else:
    sys.stderr.write("error: FIPS_mode() block not found in " + str(path) + "\n")
    sys.exit(1)
PY

for DEPENDENCY in abseil-cpp:deps/abseil-cpp libyuv:deps/libyuv/third_party/libyuv libsrtp:deps/libsrtp/third_party/libsrtp crc32c:deps/crc32c
do
    mkdir -p "${BUILD_DIR}src/third_party/${DEPENDENCY%%:*}"
    rsync -a --include='*/' --include='*.h' --include='*.inc' --exclude='*' "${BUILD_DIR}${DEPENDENCY#*:}/" "${BUILD_DIR}src/third_party/${DEPENDENCY%%:*}/"
done



LIBS=""
for ARCH in $ARCHS
do

pushd $BUILD_DIR

CURRENT_ARCH=$ARCH


OUT_DIR=$CURRENT_ARCH
mkdir -p $OUT_DIR || true
cd $OUT_DIR

cmake -G Ninja \
    -DCMAKE_OSX_ARCHITECTURES=$CURRENT_ARCH \
    -DTG_OWT_SPECIAL_TARGET=macstore \
    -DCMAKE_BUILD_TYPE=Release \
    -DNDEBUG=1 \
    -DCMAKE_C_FLAGS="$PATH_PREFIX_MAP" \
    -DCMAKE_CXX_FLAGS="$PATH_PREFIX_MAP" \
    -DCMAKE_OBJC_FLAGS="$PATH_PREFIX_MAP" \
    -DCMAKE_OBJCXX_FLAGS="$PATH_PREFIX_MAP" \
    -DTG_OWT_BUILD_AUDIO_BACKENDS=ON \
    -DTG_OWT_LIBJPEG_INCLUDE_PATH=$JPEG_DIR \
    -DTG_OWT_OPENSSL_INCLUDE_PATH=$OPENSSL_DIR \
    -DTG_OWT_OPUS_INCLUDE_PATH=$OPUS_DIR \
    -DTG_OWT_LIBVPX_INCLUDE_PATH=$LIBVPX_DIR \
    -DTG_OWT_OPENH264_INCLUDE_PATH=$OPENH264_DIR \
    -DTG_OWT_DAV1D_INCLUDE_PATH="$REPOSITORY_ROOT/core-xprojects/dav1d/build/dav1d/include" \
    -DTG_OWT_FFMPEG_INCLUDE_PATH=$FFMPEG_DIR ..

ninja
LIBS="$LIBS ${BUILD_DIR}$OUT_DIR/libtg_owt.a"
    # -DCMAKE_BUILD_TYPE=Debug

cd ..

done
#
LIB_PATH=${BUILD_DIR}webrtc
rm -rf $LIB_PATH || true
mkdir -p $LIB_PATH
lipo -create $LIBS -output "$LIB_PATH/libmac_framework_objc_static.a" || exit 1


#popd


#--developer_dir
