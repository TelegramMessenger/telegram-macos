# Building with Xcode 27

Xcode 27 supports macOS **12.0** and newer as a deployment target, but the project targets **10.13**, so the build
fails with:

```
error: The macOS deployment target 'MACOSX_DEPLOYMENT_TARGET' is set to 10.13, but the range of supported deployment target versions is 12.0 to 27.0.x.
```

After checking out the submodules, run `bash scripts/xcode27.sh apply` before building
the native libraries. The three changes below are for local builds only. Run
`bash scripts/xcode27.sh revert` before staging the files to keep your other edits.

## 1. Set the minimum macOS version to 12.0

The script raises deployment targets of 10.x and 11.x to 12.0 in the following projects.
The embedded `FocusIntents` extension keeps its deployment target of 13.0.

- `Telegram.xcodeproj` (Telegram, TelegramShare)
- `core-xprojects/Sparkle2/Sparkle.xcodeproj`, which takes it from `submodules/Sparkle/Configurations/ConfigCommon.xcconfig`
- Before running `scripts/configure_frameworks.sh`, also the native library projects it builds:
  `core-xprojects/{OpenH264,openssl,libopus,libvpx,Mozjpeg,libwebp,dav1d,ffmpeg,webrtc,tde2e,wallet-engine,mtproto-engine,nova-engine,speech-native}/*.xcodeproj`

`scripts/configure_frameworks.sh` generates `packages/WalletEngine/Sources/WalletEngineFFI/WalletEngineFFI.swift`
(git-ignored) alongside `wallet_engineFFI.xcframework` and replays its `@available(macOS 10.15, *)` annotations via
`core-xprojects/wallet-engine/wallet-engine/apply-ffi-availability.py` so the bindings still target macOS 10.13. With
Xcode 27.2, if `wallet-engine`'s host bindings build fails to load a proc-macro dylib (`can't find crate for
futures_macro`), export `CARGO_PROFILE_RELEASE_STRIP=false` before running `scripts/configure_frameworks.sh`.

Swift packages need no change: Xcode 27 builds them for 12.0 anyway. As a result, a green build no longer catches a
missing `@available(macOS 10.15, *)`.

## 2. Keep ImplicitStrongCapture a warning

Swift 6.4 adds the `ImplicitStrongCapture` warning, and `TelegramCore` treats warnings as errors. In
`submodules/telegram-ios/submodules/TelegramCore/Package.swift`, replace
`swiftSettings: [.unsafeFlags(["-warnings-as-errors"])]),` with:

```swift
swiftSettings: [
    .unsafeFlags([
        "-warnings-as-errors",
        "-Wwarning", "ImplicitStrongCapture"
    ])
]),
```

## 3. Let Xcode compile the Metal shaders

Xcode 27 copies `.copy("*.metal")` resources as source instead of compiling them, so the shaders fail to load at
runtime (call screen, dust effect). Delete the `resources: [.copy(...)]` argument from the target in:

- `packages/CallVideoLayer/Package.swift`
- `submodules/telegram-ios/submodules/MetalEngine/Package.swift`

Compiling shaders needs the Metal toolchain. If `xcodebuild -showComponent MetalToolchain` does not report it as
installed, run `xcodebuild -downloadComponent MetalToolchain`.
