# Building Telegram for macOS

The app is an Xcode workspace (`Telegram-Mac.xcworkspace`) that links a set of native
libraries built once from `core-xprojects/` and a collection of local Swift packages
from `packages/` and `submodules/telegram-ios/submodules/`. Allow network access for the first toolchain and dependency downloads.

## Requirements

- macOS on Apple Silicon or Intel. TDLib runs code generation on the host before building both slices.
- Full Xcode 16 or newer (Command Line Tools alone are not enough). Xcode 26 is what the
  team builds with. Xcode 27 supports macOS 12.0 and newer only, so it needs the local
  changes in [XCODE27.md](XCODE27.md) before anything builds. Make it the active
  developer directory:
  ```
  sudo xcode-select -s /Applications/Xcode.app/Contents/Developer
  ```
- Homebrew and these packages:
  ```
  brew install cmake ninja meson nasm yasm openssl@3 zlib autoconf libtool automake pkg-config
  ```
- A Rust toolchain via rustup. The TON wallet engine (`wallet-engine`), the on-device
  speech library (`speech-native`) and the tlottie sticker renderer are Rust libraries;
  their build scripts pick up `cargo` from `PATH` or `~/.cargo/bin` and rustup installs
  the toolchain pinned in the engine's `rust-toolchain.toml` automatically. tlottie and
  `speech-native` are built with the toolchain of `mtproto-engine`, so all Rust libraries
  in the app share one standard library.
  The widget JavaScript engine (Nova, `submodules/nova`) is the exception: it is built
  with its own pinned toolchain and keeps its standard library private (only its
  `nova_*` functions are exported).
  ```
  curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs | sh -s -- -y --profile minimal
  ```
- HTTPS access to GitHub. See [Contributing](CONTRIBUTING.md) for checkout and build commands, including the iOS-only nested dependency.

## Build the native libraries (once)

```
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer \
CMAKE_POLICY_VERSION_MINIMUM=3.5 \
bash scripts/configure_frameworks.sh
```

This takes a while, mostly because of WebRTC. The script:

1. Generates TelegramApi's SwiftPM sources with SwiftTL, then the FlatSerialization
   sources for TelegramCore with the bundled `scripts/flatc`.
2. Builds, in order, `OpenH264`, `OpenSSLEncryption`, `libopus`, `libvpx`, `Mozjpeg`,
   `libwebp`, `dav1d`, `ffmpeg`, `webrtc` (tg_owt), `tde2e`, `WalletEngine`,
   `MTProtoEngine`, `NovaEngine` and `SpeechNative` through their projects in
   `core-xprojects/<lib>/`.
   Outputs land in `core-xprojects/<lib>/build`, which is git-ignored. `WalletEngine` also
   generates `packages/WalletEngine/Sources/WalletEngineFFI/WalletEngineFFI.swift`
   and `packages/WalletEngine/wallet_engineFFI.xcframework` (both git-ignored).
   `NovaEngine` builds the widget JavaScript engine from `submodules/nova` into
   `third-party/widget-sandbox/packages/nova-engine/NovaEngineFFI.xcframework` (ignored).
   `SpeechNative` builds the on-device speech static library (`libtelegram_speech.a`) from
   `third-party/speech-native` into `core-xprojects/speech-native/build`.
3. Copies public headers into the `SharedHeaders` directories that `tgcalls`, the
   OpusBinding, FFMpegBinding, OpenSSLEncryptionProvider, libwebp and Mozjpeg packages
   expect.
4. Runs the `td` macOS cleanup for `TdBinding`.

Framework preparation compares source, toolchain and dependency fingerprints and
checks required libraries, headers and Rust binding outputs before reusing a build.
Valid cache hits skip the framework's Xcode invocation. Missing or inconsistent
outputs are repaired, and a success stamp is written only after output checks pass.
Build directories without a stamp are rebuilt rather than assumed to be complete.
To rebuild everything from scratch, put `yes` into `scripts/rebuild` (it is `no` by
default), run the script, and set it back to `no`.

`CMAKE_POLICY_VERSION_MINIMUM=3.5` is required with CMake 4, which dropped support for
the old `cmake_minimum_required` versions that mozjpeg and td still declare.

On Xcode 27, run `scripts/xcode27.sh apply` before this step: the library projects target
macOS 10.11–10.13, which Xcode 27 rejects. See [XCODE27.md](XCODE27.md).

### Rebuilding only the wallet engine

After bumping the `telegram-ios` submodule, or when `wallet_engineFFI.xcframework` or
`packages/WalletEngine/Sources/WalletEngineFFI/WalletEngineFFI.swift` is missing:

```
sh core-xprojects/wallet-engine/wallet-engine/build.sh \
  submodules/telegram-ios/third-party/wallet-engine/wallet-engine \
  core-xprojects/wallet-engine/build \
  packages/WalletEngine
```

Neither `WalletEngineFFI.swift` nor `wallet_engineFFI.xcframework` is committed; every
machine generates both through `./scripts/configure_frameworks.sh` (or the command above).

### Rebuilding only the widget engine (Nova)

`configure_frameworks.sh` rebuilds it when `submodules/nova` moves. By hand:

```
sh core-xprojects/nova-engine/nova-engine/build.sh \
  submodules/nova \
  core-xprojects/nova-engine/build \
  third-party/widget-sandbox/packages/nova-engine
```

Package resolution stops until it is built ("local binary target 'NovaEngineFFI' … does
not contain a binary artifact"), and the app never builds without it: Nova is the only
JavaScript engine widgets have. On widget-sandbox's macOS branch the `WidgetSandbox`
library the app links has no QuickJS; QuickJS is in `WidgetSandboxQuickJS`, which only
widget-sandbox's tests and tools link to compare the engines. twidget's in-process
`HTMLScript` runs on JavaScriptCore and is not linked by the app.

## Build the app

Open `Telegram-Mac.xcworkspace` in Xcode, not `Telegram.xcodeproj`. The workspace also
contains the `CodeSyntax` and `Sparkle` projects that the app links,
and a bare `Telegram.xcodeproj` build cannot find them.

Schemes:

| Scheme | Use |
|---|---|
| `Telegram` | Day-to-day development, Debug configuration (`Telegram-Mac/Debug.xcconfig`) |
| `TelegramShare` | The share extension on its own |
| `Release` | Release archives (`Telegram-Mac/Release.xcconfig`) |

From the command line:

```
bash scripts/prepare-share-loom.sh
bash scripts/xcodebuild-debug.sh -derivedDataPath "$PWD/.build/Debug" CODE_SIGNING_ALLOWED=NO build
```

The main app and share extension target macOS 10.13. Swift packages are
resolved from the local paths in the workspace; no network access is needed.

### Generated Lean sync sources

Framework setup and CI run the Lean source generator before Xcode resolves packages.
If your native libraries are already built, prepare Lean on its own before opening Xcode:

```
python3 scripts/prepare-lean-sync-core.py
```

Preparation uses Lean 4.34.1. It can use an existing pinned elan toolchain or a
toolchain supplied in `LEAN_TOOLCHAIN`. On a machine without either, preparation
downloads and checksums the pinned release and caches it under
`~/Library/Caches/TelegramBuild/Lean`.

### Generated TelegramApi sources

`scripts/configure_frameworks.sh` prepares the generated Swift and Objective-C API
sources before Xcode resolves packages. Both CI build paths run this preparation
before building or archiving. Both app targets validate the generated files with
dependency-tracked `Check TelegramApi Sources` build phases, so stale or missing
output fails the build until `python3 scripts/prepare-telegram-api.py` is run.

Generation is incremental: the schema, SwiftTL sources, generator script, selected
Swift toolchain, and generated file contents are checked. Unchanged files keep their
timestamps. Generation runs in a temporary directory and publishes only complete
output; concurrent preparation calls are serialized. Outputs and the preparation
stamp remain git-ignored.

For a checkout with existing native libraries but no generated API sources, run this
once **before opening Xcode** or invoking `xcodebuild`:

```
python3 scripts/prepare-telegram-api.py
```

This is already included in the normal framework setup and CI paths. Xcode discovers
package source files before scheme pre-actions, so a pre-action alone cannot bootstrap
missing files on the first build. If a submodule update changes the set of generated
filenames, prepare and reopen the workspace to refresh package discovery. Direct
`swift build`/`swift test` consumers should also run preparation first.

Focused verification without building the main app:

```
python3 tools/tests/telegram-api-generation/test_generation.py
python3 tools/tests/telegram-api-generation/xcode.py
python3 tools/tests/no-paid-messages-token/run.py
```

The Xcode test builds a temporary command-line app against a clean copy of TelegramApi,
then checks incremental generation, schema changes, and failed-generator handling.
It prints the temporary directory containing its build logs.

## Localized strings

`Telegram-Mac/en.lproj/Localizable.strings` is UTF-16; keep it that way when editing.
Use target-local `L` accessors in Swift and `l10n("Key")` in Loom. After adding a
key and its use, run:

```
tools/l10n gen
tools/l10n lint
```

The generator writes `Strings+<Target>.swift` under each target that uses
localized keys. Pass a target or package name to `tools/l10n gen` to regenerate
only those targets. `sh tools/swiftgen.sh` runs the same generator.

To name the arguments of a new Swift accessor, add a catalog comment like
`/* l10n-params: sender, amount */` above its English entry.

CI uses `tools/l10n gen --check --check-translations` to validate generated
accessors and bundled translations. Run the same check against your staged
files with `git -c core.hooksPath=.githooks commit`.
If this checkout already has `extensions.worktreeConfig` enabled, you can set
`git config --worktree core.hooksPath .githooks` for future commits here.

## Running package tests

The Swift packages can be tested on their own without building the app, for example:

```
cd packages/WalletEngine && swift test

```

## Troubleshooting

- **CMake complains about `cmake_minimum_required`**: export
  `CMAKE_POLICY_VERSION_MINIMUM=3.5` before running `configure_frameworks.sh`.
- **clang error about `lifetimebound` in abseil** while building webrtc: run
  `scripts/setup_build_env.sh` again; it applies the patch.
- **Xcode reports a missing library or `SharedHeaders` directory**: a library was skipped
  because a stale `core-xprojects/<lib>/build` directory existed. Delete it and rerun
  `configure_frameworks.sh`.
- **`wallet_engineFFI.xcframework` or `WalletEngineFFI.swift` not found**: the wallet engine
  bindings were not generated yet (or Rust was not available when the frameworks were built).
  Install rustup, then rerun `./scripts/configure_frameworks.sh` or the wallet engine
  build script above.
- **`local binary target 'NovaEngineFFI' … does not contain a binary artifact`**: the Nova
  widget engine was not built. Rerun `configure_frameworks.sh` or the Nova build above.
- **`cargo` not found although Rust is installed**: the engine build script looks in
  `PATH` and `~/.cargo/bin`; export `CARGO=/path/to/cargo` if it lives elsewhere.
- **`LiteHTMLParser.xcframework` is missing** (SwiftPM names it while resolving twidget): run
  `sh core-xprojects/litehtml-parser/build.sh` or rerun `configure_frameworks.sh`. It builds litehtml's
  html5ever parser from `third-party/twidget/litehtml/html5` with the engines' Rust toolchain.
- **`library 'telegram_speech' not found`**: `core-xprojects/speech-native/build/libtelegram_speech.a`
  is missing. Run `bash core-xprojects/speech-native/speech-native/build.sh third-party/speech-native core-xprojects/speech-native/build`
  or rerun `configure_frameworks.sh`.
- **`library 'tlottie' not found`**: `core-xprojects/tlottie/build/libtlottie.a` is missing.
  Run `sh core-xprojects/tlottie/build.sh` or rerun `configure_frameworks.sh`.
- **`duplicate symbol '_rust_eh_personality'`**: tlottie was built with a different Rust
  toolchain than the engines. Delete `core-xprojects/tlottie/build` and rerun
  `sh core-xprojects/tlottie/build.sh`.
- **CodeSyntax or Sparkle not found**: you opened `Telegram.xcodeproj`. Open the
  workspace instead.
- **"The macOS deployment target 'MACOSX_DEPLOYMENT_TARGET' is set to 10.13, but the range
  of supported deployment target versions is 12.0 to 27.0.x"**: you are building with
  Xcode 27. Run `scripts/xcode27.sh apply` ([XCODE27.md](XCODE27.md)), and
  `scripts/xcode27.sh revert` before committing.
- **TelegramCore fails to build right after a `telegram-ios` submodule bump**: newly
  imported modules must be listed in
  `submodules/telegram-ios/submodules/TelegramCore/Package.swift`; add the missing
  dependencies there.
