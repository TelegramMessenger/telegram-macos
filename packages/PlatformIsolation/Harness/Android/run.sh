#!/bin/bash
set -euo pipefail
scratch="${1:?Provide a writable scratch directory}"
harness="$(cd "$(dirname "$0")" && pwd)"
sdk="${ANDROID_HOME:-$HOME/Library/Android/sdk}"
export ANDROID_NDK_HOME="${ANDROID_NDK_HOME:-$sdk/ndk/30.0.16248370}"
export JAVA_HOME="${JAVA_HOME:-/opt/homebrew/opt/openjdk@21/libexec/openjdk.jdk/Contents/Home}"
swift="${ANDROID_SWIFT:-$HOME/Library/Developer/Toolchains/swift-6.4.4-RELEASE.xctoolchain/usr/bin}"
runtime="$HOME/Library/org.swift.swiftpm/swift-sdks/swift-6.4.4-RELEASE_android.artifactbundle/swift-android/swift-resources/usr/lib/swift-aarch64/android"
ndk="$(echo "$ANDROID_NDK_HOME"/toolchains/llvm/prebuilt/*)"
export PATH="$swift:$JAVA_HOME/bin:$sdk/build-tools/35.0.0:$sdk/platform-tools:$PATH"
platform="$sdk/platforms/android-35/android.jar"
package=org.telegram.lab.isolated
mkdir -p "$scratch"
scratch="$(cd "$scratch" && pwd)"
build=(swift build -c release --package-path "$harness" --scratch-path "$scratch/build" --swift-sdk swift-6.4.4-RELEASE_android --triple aarch64-unknown-linux-android28)
"${build[@]}"
products="$("${build[@]}" --show-bin-path)"
app="$(mktemp -d "$scratch/app.XXXXXX")"
trap 'rm -rf "${app:?}"; adb uninstall "$package" > /dev/null 2>&1 || true' EXIT
libraries="$app/lib/arm64-v8a"
mkdir -p "$libraries" "$app/classes"
for library in "$products"/*.so; do "$ndk/bin/llvm-strip" --strip-unneeded -o "$libraries/$(basename "$library")" "$library"; done
for name in NotIsolatedHelper ExportedHelper; do cp "$libraries/libIsolatedFixtureHelper.so" "$libraries/lib$name.so"; done
cp "$ndk/sysroot/usr/lib/aarch64-linux-android/libc++_shared.so" "$libraries/"
for name in BlocksRuntime dispatch Foundation FoundationEssentials FoundationInternationalization _FoundationICU swift{Android,Core,Dispatch,Observation,Synchronization,_Builtin_float,_Concurrency,_RegexParser,_StringProcessing,_Volatile,_math}; do
    cp "$runtime/lib$name.so" "$libraries/"
done
find "$harness/java" "$harness/../../Android/java" -name '*.java' -print0 | xargs -0 javac --release 11 -Xlint:-options -classpath "$platform" -d "$app/classes"
find "$app/classes" -name '*.class' -print0 | xargs -0 d8 --release --min-api 28 --lib "$platform" --output "$app"
aapt2 link -I "$platform" --manifest "$harness/AndroidManifest.xml" -o "$app/base.apk"
(cd "$app" && zip -q -0 base.apk classes.dex && zip -q -1 base.apk lib/arm64-v8a/*.so)
zipalign -f -p 4 "$app/base.apk" "$app/aligned.apk"
[[ -f "$scratch/debug.jks" ]] || keytool -genkeypair -keystore "$scratch/debug.jks" -storepass android -keypass android -alias debug -keyalg RSA -validity 3650 -dname 'CN=Android Debug'
apksigner sign --ks "$scratch/debug.jks" --ks-pass pass:android --out "$app/checks.apk" "$app/aligned.apk"
adb install -r -t "$app/checks.apk" > /dev/null
adb logcat -c
adb shell am instrument -w "$package/.Checks" | tee "$scratch/result.txt"
adb logcat -d > "$scratch/logcat.txt"
if adb shell ps -A -o USER,NAME | grep "$package:"; then echo "FAIL helpers are left behind"; exit 1; fi
grep -q '^RESULT PASS' <(sed 's/^INSTRUMENTATION_RESULT: stream=//' "$scratch/result.txt")
