#!/bin/bash
set -euo pipefail
unset CDPATH
here="$(cd "$(dirname "$0")" && pwd)"
host="$(dirname "$here")"
root="$(cd "$host/../.." && pwd)"
loom="$root/packages/Loom/Devkit/android"

export ANDROID_HOME="${ANDROID_HOME:-$HOME/Library/Android/sdk}"
export ANDROID_NDK_HOME="${ANDROID_NDK_HOME:-$ANDROID_HOME/ndk/28.2.13676358}"
export JAVA_HOME="${JAVA_HOME:-/opt/homebrew/opt/openjdk@21/libexec/openjdk.jdk/Contents/Home}"
export RUSTUP_TOOLCHAIN="${RUSTUP_TOOLCHAIN:-1.100.0}"
swift_version=6.4.4-RELEASE
export PATH="$HOME/Library/Developer/Toolchains/swift-$swift_version.xctoolchain/usr/bin:$HOME/.cargo/bin:$JAVA_HOME/bin:$ANDROID_HOME/build-tools/36.0.0:$PATH"

configuration="${CONFIGURATION:-debug}"
scratch="${SCRATCH:-$host/.build/android}"
jobs="${JOBS:-$(sysctl -n hw.ncpu)}"
mkdir -p "$scratch"
scratch="$(cd "$scratch" && pwd)"

platform="$ANDROID_HOME/platforms/android-36/android.jar"
ndk="$(echo "$ANDROID_NDK_HOME"/toolchains/llvm/prebuilt/*)"
sysroot="$ndk/sysroot/usr/lib/aarch64-linux-android"
runtime="${SWIFT_RUNTIME:-$HOME/Library/org.swift.swiftpm/swift-sdks/swift-${swift_version}_android.artifactbundle/swift-android/swift-resources/usr/lib/swift-aarch64/android}"

export LOOM_PORTABLE=1
export PYTHON="${PYTHON:-$(python3 -c 'import sys; print(sys.executable)')}"
export LOOM_ANDROID_HOST="${LOOM_ANDROID_HOST:-$scratch/window/aarch64-linux-android/release}"
export TELEGRAM_ANDROID_MEDIA_NATIVE="${TELEGRAM_ANDROID_MEDIA_NATIVE:-$scratch/media-native/lib}"
products="${PRODUCTS:-}"

if [[ "${SKIP_SWIFT:-0}" != 1 ]]; then
    export TELEGRAM_ENGINE="${ENGINE:-${TELEGRAM_ENGINE:?Stage the engine with tools/engine/stage.py and name its folder in ENGINE}}"
fi
if [[ -n "${TELEGRAM_ENGINE:-${ENGINE:-}}" ]]; then
    export TELEGRAM_ENGINE="$(cd "${ENGINE:-$TELEGRAM_ENGINE}" && pwd)"
    export CLIENT_NATIVE_LIBRARY="$TELEGRAM_ENGINE/native/target/aarch64-linux-android/release"
fi
build=(swift build --package-path "$host" --scratch-path "$scratch/swift" --swift-sdk "swift-${swift_version}_android" --triple aarch64-unknown-linux-android28 --toolset "$host/Android/toolset.json" -c "$configuration")

if [[ "${SKIP_SWIFT:-0}" != 1 ]]; then
    (cd "$TELEGRAM_ENGINE/native" && cargo ndk -t arm64-v8a --platform 28 build --release --lib -j "$jobs")
    cp "$loom/Cargo.lock" "$here/window/Cargo.lock"
    (cd "$here/window" && cargo ndk -t arm64-v8a --platform 28 build --release --lib --target-dir "$scratch/window" -j "$jobs")
    bash "$here/build-media-native.sh" "$(dirname "$TELEGRAM_ANDROID_MEDIA_NATIVE")" android-lottie-helper,android-image-helper
    "$ndk/bin/aarch64-linux-android28-clang" -std=c11 -Oz -shared -fPIC -fvisibility=hidden \
        -Wl,-soname,libMediaContext.so,-z,max-page-size=16384,--no-undefined "$here/media-context.c" -o "$TELEGRAM_ANDROID_MEDIA_NATIVE/libMediaContext.so"
    "${build[@]}" --product Telegram --jobs "$jobs"
    "${build[@]}" --product LottieRenderService --jobs "$jobs"
    "${build[@]}" --product ImageDecodeService --jobs "$jobs"
fi
if [[ -z "$products" ]]; then products="$("${build[@]}" --show-bin-path)"; fi
[[ -f "$products/libTelegram.so" ]] || { echo "$products has no libTelegram.so"; exit 1; }

apk="$scratch/apk"
rm -rf "$apk"
mkdir -p "$apk/lib" "$apk/assets" "$apk/classes" "$apk/icons"

if [[ -n "${TELEGRAM_PHONE_LAB:-}" && -f "${LAB_BASE:-}" ]]; then
    cp "$LAB_BASE" "$apk/base.apk"
else
    python3 -B -I "$root/skins/pack.py" --official
    python3 -B "$here/pack.py" files --products "$products" --configuration "$configuration" --folder "$apk/app" --archive "$apk/assets/app.tar"

    icon="$root/Telegram-Mac/Assets.xcassets/AppIcon.appiconset/Logo_512.png"
    for density in mdpi:48 hdpi:72 xhdpi:96 xxhdpi:144 xxxhdpi:192; do
        mkdir -p "$apk/icons/mipmap-${density%:*}"
        sips -Z "${density#*:}" "$icon" --out "$apk/icons/mipmap-${density%:*}/icon.png" > /dev/null
    done
    java=("$loom/java" "$here/java" "$root/packages/PlatformIsolation/Android/java")
    manifest="$here/AndroidManifest.xml"
    if [[ -n "${TELEGRAM_PHONE_LAB:-}" ]]; then
        java+=("$loom/lab/LabActivity.java")
        manifest="$TELEGRAM_PHONE_LAB/AndroidManifest.xml"
    fi
    find "${java[@]}" -name '*.java' -print0 | xargs -0 javac --release 11 -Xlint:-options -classpath "$platform" -d "$apk/classes"
    find "$apk/classes" -name '*.class' -print0 | xargs -0 d8 --min-api 28 --lib "$platform" --output "$apk"
    aapt2 compile --dir "$here/res" -o "$apk/res.zip"
    aapt2 compile --dir "$apk/icons" -o "$apk/icons.zip"
    aapt2 link "$apk/res.zip" "$apk/icons.zip" -I "$platform" --manifest "$manifest" -A "$apk/assets" -0 tar -o "$apk/base.apk"
    (cd "$apk" && zip -q -0 base.apk classes.dex)
    if [[ -n "${TELEGRAM_PHONE_LAB:-}" && -n "${LAB_BASE:-}" ]]; then
        cp "$apk/base.apk" "$LAB_BASE.tmp"
        mv "$LAB_BASE.tmp" "$LAB_BASE"
    fi
fi
python3 -B "$here/pack.py" libraries --readelf "$ndk/bin/llvm-readelf" --system "$sysroot/28" --search "$products" --search "$TELEGRAM_ANDROID_MEDIA_NATIVE" --search "$LOOM_ANDROID_HOST" --search "$runtime" --search "$sysroot" --output "$apk/lib/arm64-v8a" "$LOOM_ANDROID_HOST/libloomhost.so" "$products/libTelegram.so" "$products/libImageDecodeService.so" "$products/libLottieRenderService.so"
(cd "$apk" && zip -q -1 base.apk lib/arm64-v8a/*.so)
zipalign -f -P 16 4 "$apk/base.apk" "$apk/aligned.apk"
[[ -f "$scratch/debug.jks" ]] || keytool -genkeypair -keystore "$scratch/debug.jks" -storepass android -keypass android -alias androiddebugkey -keyalg RSA -validity 3650 -dname 'CN=Android Debug'
apksigner sign --ks "$scratch/debug.jks" --ks-pass pass:android --out "$scratch/TelegramAndroid.apk" "$apk/aligned.apk"
apksigner verify "$scratch/TelegramAndroid.apk"
rm -f "$apk/base.apk" "$apk/aligned.apk"
echo "$scratch/TelegramAndroid.apk"
