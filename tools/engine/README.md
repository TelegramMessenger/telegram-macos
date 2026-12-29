# Engine for Linux and Windows

`stage.py` makes a Swift package of the engine that builds on Linux and Windows: Postbox, TelegramCore, SwiftSignalKit, TelegramApi, the modules they need and the sources of the Rust library with the MTProto engine. It takes the sources of `submodules/telegram-ios` and never edits them. The packages in `packages/` take their engine modules from this package on Linux and Windows when `TELEGRAM_ENGINE` holds its absolute path, and `tools/lint-linux` checks against it.

## Stage

`stage.py` needs Git, Swift 6.2 and Python 3.10 or newer and runs the same way on Linux, Windows and macOS. On Windows install Swift 6.4.4 without its assertions, which stop the compiler while it builds TelegramCoreBackend in debug mode: `swift-6.4.4-RELEASE-windows10-arm64.exe OptionsInstallAssertsToolchain=0 OptionsInstallNoAssertsToolchain=1`. The submodules need their history, so don't fetch them with `--depth`.

```sh
git submodule update --init -- submodules/telegram-ios
git -C submodules/telegram-ios submodule update --init -- third-party/mtproto-engine
python3 -B tools/engine/stage.py <folder>
export TELEGRAM_ENGINE=<folder>
swift build --package-path packages/SharedCore
swift build --package-path packages/Localization
swift build --package-path packages/InAppSettings
bash rust/app/build.sh
TELEGRAM_RUST_STANDALONE=1 swift test --package-path packages/FoundationUtils --filter FoundationUtilsTests
```

On Windows run `rust/app/build.sh` in Git Bash. In PowerShell set the variables with `$env:TELEGRAM_ENGINE = "<folder>"` and `$env:TELEGRAM_RUST_STANDALONE = "1"`.

The pinned commit of `submodules/telegram-ios` is not public. A public checkout takes the branch `loom-macos-pin`, which holds the newest public sources, instead of the first line. It needs no SSH key:

```sh
git clone --filter=blob:none --single-branch --branch loom-macos-pin https://github.com/TelegramMessenger/Telegram-iOS.git submodules/telegram-ios
```

- Without the variable the packages stop with a message that names it. `FoundationUtils` still builds then, without `FileDownloadSignal.swift` and `ResourcesQueue.swift`, and so do `InstantPageCore`, without its `Article` folder, `HiddenChats`, with `HiddenSpace` alone, and `EmojiAnimations`, without the files its `Package.swift` excludes, so their parser and storage tests need no engine. `InstantPageUI` keeps only `InstantPageState` then, and `LottiePlayer` offers only `LottieFrameStorage` and its tests.
- Building a package needs no Rust. A program or test that links Postbox or TelegramCore also needs `cargo build --release --manifest-path native/Cargo.toml` first, and ALSA (`libasound2-dev`) on Linux. Run it inside the folder: its `.cargo/config.toml` lets the `aes` crate use the AES instructions of ARM64 processors. Your own flags in `RUSTFLAGS` override that file, so add `--cfg aes_armv8` to them. `CLIENT_NATIVE_LIBRARY` names another folder for the library.
- A program or test that links `PlatformServices` needs `loom_bridge`, the Rust library of this repository. `rust/app/build.sh` makes it and needs the submodule `packages/Loom`. Set `TELEGRAM_RUST_STANDALONE=1` for the command too. Without it the packages leave `loom_bridge` out, because the app has the same code in its window library, and the link stops with undefined symbols such as `loom_bridge_free`.
- The engine takes `PlatformServices` from this checkout's `packages`, so each checkout needs an engine folder of its own.
- Run the command again after the submodule or `tools/engine` changed. It updates the engine and keeps `<folder>/cache` and the builds. It refuses a folder that holds another package. A second staging or `--save` command for the same folder is refused while the first is running; retry it after the first finishes.
- The chosen output folder may be reached through a symbolic link. Its managed roots (`cache`, `cache/base`, `.cargo`, `Sources`, `Tests`, `engine`, `native`) must not themselves be symbolic links: staging refuses them before updating the engine.
- On macOS the packages use the submodules and ignore the variable. `LOOM_PORTABLE=1 swift package describe` shows the Linux and Windows graph there.
- The image `swift:6.4.4-noble` has no Python: run `apt-get update && apt-get install -y python3` in it first, and `git config --global --add safe.directory '*'` if the checkout belongs to another user.

Four groups of sources are not in Git: `FlatSerialization`, the Lean sync core and its bindings for TelegramCore and Postbox. `stage.py` copies them from `submodules/telegram-ios` when they were generated there, and otherwise makes them in `<folder>/cache` with flatc 24.12.23 and Lean 4.36.0. Use `stage.py --jobs N <folder>` to limit the SwiftTL build and the parallel FlatBuffers and Lean source-generation steps. The packager forwards its explicit `--jobs` here too. Without it, each step keeps its existing default. It uses the ones on `PATH` (for Lean also `LEAN_TOOLCHAIN` and elan's) or downloads the official releases and checks their SHA-256. Lean is a 0.9 GB download and 2.6 GB unpacked; `<folder>/cache/lean-4.36.0` can go once the engine is staged. flatc has no release for Linux on ARM64, so `stage.py` compiles it there from the sources of the same version, with `clang++` or `c++`. On macOS, install any missing tools or generate the sources in the submodule.

`scripts/prepare-flat-serialization.py` records the models, generators and Swift outputs in `.build/flat-serialization.stamp`. Both preparation and staging check their contents before reuse. With the three Lean groups already prepared, a missing or outdated stamp sends only FlatSerialization through the engine cache. On Apple silicon Macs the repository's `scripts/flatc` also works if the requested version is missing from `PATH`.

`scripts/prepare-lean-sync-core.py` records the inputs and all three Lean output groups in `.build/lean-sync-core-generation/state.json`. Staging checks the recorded Lean version, package sources, build driver, runtime exports, preparation script and every generated C, header and Swift file before reusing the groups together. A match needs no Lean installation. Missing, unreadable or stale state sends all three groups through the engine cache. On macOS, if Lean is missing from `PATH`, the generator can also use the pinned toolchain in `~/Library/Caches/TelegramBuild/Lean`.

## Passcode

`PasscodeCore` and `PasscodeAccountManager` are staged too. A passcode sealed by the Mac app opens here when the credential and the device secret are there. New passcodes are derived with Argon2id (64 MiB, 8 passes, 1 lane) instead of PBKDF2, so the Mac app doesn't open those.

- `SecretsFile` keeps the passcode's secrets in one encrypted file, `wallet.secrets`, which the app names at start with `PasscodeSecrets.use`. Without it every operation throws `unavailable`. A damaged or unknown file is an error and is never overwritten; `erase()` removes it.
- No key is made before the user has set a passcode or called `continueWithoutPasscode()`. Without a passcode the file holds its own key, so whoever reads the file reads the secrets.
- Biometrics are refused with `biometricsUnavailable` and nothing is written for them. On a Mac the system itself releases the key only to an enrolled finger.
- `PortableCrypto` has the part of CryptoKit that these modules use, on top of `native/`.

The tests need the library from `native/` and `loom_bridge`, see [Stage](#stage). On Windows run these lines in Git Bash:

```sh
bash rust/app/build.sh
(cd <folder> && cargo build --release --manifest-path native/Cargo.toml)
TELEGRAM_RUST_STANDALONE=1 swift build --package-path <folder> --product TelegramEnginePackageTests
TELEGRAM_RUST_STANDALONE=1 swift test --package-path <folder> --skip-build
```

## Wallet

`WalletContext` is staged too. It needs the wallet engine, so the package has the module only when `packages/WalletEngine` was built before staging (see its README). `packages/WalletUI` builds its pages and their tests under the same condition.

- The wallet's secrets have no store yet: every operation throws and nothing is opened or created. All calls to the store are in `WalletSecrets.swift`, which saves and resets with the functions every `PlatformSecrets` shares.
- A write that can't read the old secret first writes nothing. Every write is read back. A reset that can't list or can't remove everything is an error.

## Windows x64 and ARM64

Everything runs in PowerShell on the machine itself. The checkout can have any `core.autocrlf` and `core.symlinks` setting: the staged sources are the same, byte for byte, as on Linux. Install, all for the machine's own processor:

- Visual Studio 2022 or newer, or its Build Tools, with the C++ build tools and a Windows SDK. On ARM64 add the C++ ARM64 build tools.
- Swift 6.4.4 from [swift.org](https://www.swift.org/install/windows/), without its assertions, as [Stage](#stage) shows.
- Rust 1.96.1 or newer from [rustup.rs](https://rustup.rs) with its default `x86_64-pc-windows-msvc` or `aarch64-pc-windows-msvc` toolchain.

Keep `<folder>` short: Swift and Cargo add long paths below it. Swift for Windows fails on paths with accents or non-Latin letters, so the checkout, `<folder>` and `TEMP` must not have any. If Git can't check out a submodule, run `git config --global core.longpaths true`.

## Parts

| Path | What it is |
|---|---|
| `stage.py` | Copies the sources, renames POSIX calls to the portable layer, generates the pure-Swift API and applies the patch |
| `files.py` | Copying, mirroring, unpacking and patching with the same result on every system |
| `generated.py` | Makes the sources that are not in Git with flatc and Lean |
| `Package.swift` | The manifest of the staged package |
| `Patches/engine.patch` | Edits to telegram-ios sources that Linux and Windows need |
| `Shims/` | Portable replacements for Apple and Objective-C modules |
| `Tests/` | `EngineTests`: file calls, network state, proxy logs, the system proxy, the release of a database, damaged databases and files that another program holds. [Passcode](#passcode) has the commands that run them |
| `native/` | One Rust library: the MTProto engine, its TLS connections and web proxies (`src/carriers`), the CommonCrypto functions we use, AES-GCM and HKDF, gzip, big numbers, sound output and, on Linux and Windows, the microphone. `cargo test --manifest-path native/Cargo.toml` in the staged folder runs every kind of proxy against servers on the same machine |

## Change a patched file

Edit it in `<folder>/Sources` or `<folder>/engine`, then record it and stage again:

```sh
python3 -B tools/engine/stage.py --save <folder>
python3 -B tools/engine/stage.py <folder>
```

`--save` compares with the unpatched copy in `<folder>/cache/base`, so stage once before editing. It leaves the parts of the patch that still give the staged files as they are. Edit the shims, `native` and `Package.swift` here, not in the folder.

If another folder has saved changes to `engine.patch` or your folder predates `cache/patch.stamp`, `--save` refuses to overwrite the patch. Copy your edits outside the staged folder before staging again. Reapply them to the updated sources, then run `--save`. Only one folder can save to the same patch at a time.

Tests of the scripts: `python3 -B -m unittest discover -s tools/engine -p 'test_*.py'`.
