# How to

Task recipes for coding agents. Each one lists the steps, the files to touch, the docs that hold the details and how to prove the change. `tools/tgdocs/tgdocs how "<task>"` prints the recipe that matches a task; `tools/tgdocs/tgdocs how` lists them all. The rules in [AGENTS.md](../AGENTS.md) apply to every recipe. Run commands from the root after the [quickstart](START_HERE.md#agent-quickstart). Replace angle-bracket placeholders with your own values.

## Add a screen, modal or panel

1. Read [START_HERE §5](START_HERE.md#5-creating-a-new-screen), the [design guidelines](loom/design/guidelines.md) and [snippets](loom/design/snippets.md). Find the feature with `tools/tgdocs/tgdocs modules settings` and `tools/tgdocs/tgdocs module SettingsUI`, replacing the example names.
2. From the root run `export PATH="$PWD/tools/loom:$PATH"`. Then run `loom new screen demo.send` in `packages/<Pkg>/Sources/<Pkg>/Loom/` with an unused ID. Replace the sample body, `.mock.json` data and `.test.loom` assertion. Return to the root.
3. Compose skin contracts and prelude components. Keep state, formatting, bindings and actions in Loom. Use `meta presentation = "modal"` for a modal. Follow [Add or change a string](#add-or-change-a-string) for visible text.
4. Reuse `app.*` and [shared data](loom/screens/app-data.md). For missing reads or effects use [generated bindings](#add-a-loom-library-function) from `packages/LoomTelegram/Sources/LoomTelegram/Resources/TelegramLibraries.json`. Existing screen libraries may only shrink.
5. Declare what the screen needs in its header (`requires account, peerId`) and open it with `LoomScreens.open`, `ui.open` or an existing `navigate.*` action. See the [frozen account example](START_HERE.md#worked-example-the-frozen-account-notice-settingsui).
6. [Review live](#fix-a-ui-bug-in-a-loom-screen) with `tools/tgdev/tgdev shot --window <id> -o <file>.png` in day and night. For skin edits keep `python3 -B skins/pack.py skins/<skin> --watch` running. Test changed Swift bindings per [§7](START_HERE.md#7-testing) and run the [pre-commit checks](#check-a-change-before-committing).

## Add a setting or a toggle to a Settings page

1. Run `tools/tgdocs/tgdocs where "Check Spelling While Typing"` with a nearby title. In [settings.general.loom](../packages/SettingsUI/Sources/SettingsUI/Loom/settings.general.loom), trace `spellWhileTyping` from `settings.get("input.spell_check")` through `settingKeys`, `switches()` and the `SettingsPage` row to `on toggle(id)`.
2. Check the [settings allow-list](loom/screens/app-data.md#settings-allow-list). For a new local key follow the matching storage helper in `LoomAppSettingsCatalog.make` in [LoomAppDataAppBackend.swift](../packages/TelegramCoreBackend/Sources/TelegramEngineBackend/LoomAppDataAppBackend.swift). Update the table and `documentedKeys` in [the backend tests](../packages/TelegramCoreBackend/Tests/TelegramEngineBackendTests/LoomAppDataAppBackendTests.swift). Use TelegramEngine for server settings.
3. Add the localized row using the existing contracts. Include its state in the mock and check the expected write as in [settings.general.test.loom](../packages/SettingsUI/Sources/SettingsUI/Loom/settings.general.test.loom). Add searchable entries to [settings.search.catalog.loom](../packages/SettingsUI/Sources/SettingsUI/Loom/settings.search.catalog.loom) with a stable ID and route.
4. [Verify live](START_HERE.md#4-fixing-a-ui-bug) in both themes, reopen the page to check persistence and follow the [pre-commit checks](#check-a-change-before-committing).

## Build a settings page, info sheet or list with no Swift

For an existing registration, use [shared sources and actions](loom/screens/app-data.md) with `SettingsPage`, `InfoSheet` or `ListPage`. Follow [settings.general](../packages/SettingsUI/Sources/SettingsUI/Loom/settings.general.loom) or [passkeys.frozenaccount](../packages/SettingsUI/Sources/SettingsUI/Loom/passkeys.frozenaccount.loom) for state and events. New IDs still need [registration](START_HERE.md#5-creating-a-new-screen). Review [markup changes live](#fix-a-ui-bug-in-a-loom-screen).

## Write a settings page or a form with page kits

Use `SettingsPage` or `FormPage` with literal sections and rows. Give rows stable IDs. Follow `on toggle(id)` and `on open(id)` in [settings.general.loom](../packages/SettingsUI/Sources/SettingsUI/Loom/settings.general.loom). Use `hidden` for conditional rows. For custom row or section slots compose existing skin contracts. Run `tools/loom/loom docs prelude/page-kits` for the fields and events.

## Add a Loom library function

1. Check the [catalog](../packages/LoomTelegram/Sources/LoomTelegram/Resources/TelegramLibraries.json) and `tools/tgdocs/tgdocs where account.config` with the desired call. Reuse shared actions for navigation, copy, toast and premium. Keep presentation logic in Loom.
2. For a missing operation, declare its `name`, `kind`, `access` and `summary` in `TelegramLibraries.json`. Supply `parameters` and `parameterTypes` for arguments and `optional` for a trailing optional count. Keep app-only calls at `app` access.
3. Import the library in Loom. Write the typed Swift binding at its use site. Compare `app.paymentInfo` in [payments.checkout.loom](../packages/StarsUI/Sources/StarsUI/Loom/payments.checkout.loom) with `libraries.bind.app.paymentInfo` in [PaymentSheet.swift](../packages/StarsUI/Sources/StarsUI/PaymentsUI/PaymentSheet.swift).
4. Run `python3 -B tools/loom-bindings gen` and `python3 -B tools/loom-bindings gen --check`. Include the generated file, as in [StarsUI](../packages/StarsUI/Sources/StarsUI/LoomBindings+StarsUI.generated.swift). Use shared record encoding and engine-call helpers. A source emits raw TelegramEngine values and disposes subscriptions on cancellation. Actions run side effects.
5. Follow [Shrink a screen library](#shrink-a-screen-library), [test the interface](#write-a-flow-test-for-a-screen) and run the [checks](#check-a-change-before-committing).

## Shrink a screen library

Move formatting, grouping, validation and UI decisions into Loom. Replace manual argument decoding, record construction and duplicate actions with [typed bindings and shared helpers](#add-a-loom-library-function). Never access Postbox from a screen library. Delete the Swift you replace.

Run `python3 -B tools/lint-libraries --ci`. Existing libraries cannot grow. New libraries start with no banned patterns. A library over 500 lines needs a reason in `tools/lint-libraries.allow.json`. After shrinking, adding or deleting a library run `python3 -B tools/lint-libraries --update-baseline` and review the diff. After deleting Swift lower the size ceilings with `python3 -B tools/lint-swift-size --update-baseline`. Never raise a baseline to pass.

## Add a Telegram API read for Loom (`import telegram`)

1. Bindings are generated. Add the TelegramEngine method to `BINDINGS` in `tools/loom-telegram-gen/surface.py` with `api("<area>.<name>", "<permission>", "live"|"once"|"progressive"|"sync", …)`; record fields come from `MODELS` in the same file; `tools/loom-telegram-gen/classification.py` decides what is read-only, sensitive or excluded.
2. Run `tools/loom-telegram-gen/run`. It needs TelegramCore sources: initialise `submodules/telegram-ios` or set `TELEGRAM_ENGINE_SOURCES`. It rewrites `TelegramReadSource.generated.swift` and `TelegramWriteOperation.generated.swift` in `packages/LoomTelegramAPI/Sources/LoomTelegramAPI`, the read backend, read models and write backend in `packages/TelegramCoreBackend/Sources/TelegramEngineBackend`, and [engine/telegram-api.md](loom/engine/telegram-api.md). Never edit the generated files by hand.
3. Check with `tools/loom-telegram-gen/run --check` and `tools/loom-telegram-gen/test`, then the package tests listed in telegram-api.md "Verification and performance".

Read: [engine/telegram-api.md](loom/engine/telegram-api.md) (delivery modes, source contract, pagination, permissions). Plugins reach these reads only with the matching `*.read` grant ([plugins/permissions.md](loom/plugins/permissions.md)).

## Port a feature from telegram-ios

1. Run `git submodule update --init -- submodules/telegram-ios` to use the recorded pin. Run `tools/tgdocs/tgdocs ios "Frozen Account"` with your feature, key or type. Compare ranked sources, available iOS guides and existing macOS screens.
2. Read [PORTING_FROM_IOS.md](PORTING_FROM_IOS.md). Check the active code path, server defaults, API edge cases and state transitions. Reuse shared TelegramEngine logic.
3. Follow [Add a screen](#add-a-screen-modal-or-panel) for UI. Preserve motion timing and support macOS keyboard, pointer, resizing and 10.13 availability. Verify both themes and test the intended behavior per [§7](START_HERE.md#7-testing).

## Add or change a string

1. Reuse an existing key when the meaning matches. Preserve the UTF-16 BOM in `Telegram-Mac/en.lproj/Localizable.strings`. See [LocalizationArchitecture.md](swift/LocalizationArchitecture.md) for the append command and accessor naming.
2. Use `l10n("FreezeAccount.Title")` with your key in Loom or the matching typed `L` accessor in Swift. Supply `_one` and `_other` for plural counts.
3. After changing keys or their uses run `python3 -B tools/l10n gen` and include changed `Strings+<Target>.swift` files. Verify with `python3 -B tools/l10n gen --check --check-translations`. English strings reload live.

## Update the phone number rules

1. Check out the metadata of libphonenumber with `git submodule update --init -- submodules/telegram-ios`, or name another copy of its `submodules/libphonenumber/Sources` with `--metadata <folder>`.
2. Run `python3 -B tools/phone-numbers` and commit `packages/Strings/Sources/PhoneNumbers/PhoneNumberTable.swift` and `rust/phone-numbers/src/table.rs`. Never edit them by hand. `--check` only compares.
3. Add a sample for every new calling code to `PhoneNumberSamples.swift`. Prove: `swift test --package-path packages/Strings --filter PhoneNumbersTests` and `cargo test -p telegram-phone-numbers` in `rust/`.

## Fix a UI bug in a Loom screen

1. Read [START_HERE §4](START_HERE.md#4-fixing-a-ui-bug) and the [design guidelines](loom/design/guidelines.md). Use the same `TG_ISOLATED_PROFILE` for Debug and [Dev Inspector](loom/tools/dev-inspector.md). [Test the screen](#test-a-screen) first.
2. Edit the checkout document live using skin contracts. For skin edits select the skin and run `python3 -B skins/pack.py skins/<skin> --watch` while editing. Keep visual modifiers inside shared components.
3. Capture before and after with `tools/tgdev/tgdev shot --window <id> -o <file>.png`. Review both themes. Markup alone needs no rebuild, relaunch or tests. See [§5](START_HERE.md#verify-before-committing) for Swift or contract changes and [pre-commit checks](#check-a-change-before-committing).

## Fix a crash from a crash report

1. For a raw `.ips` match the build, architecture and binary UUID to the correct dSYM ([symbolication](CRASH_REPORTS.md#symbolicate-a-raw-report-yourself)). Build numbers alone do not identify Git tags.
2. Trace the crashed thread to a relevant frame. Use `tools/tgdocs/tgdocs where LoomScreenRegistry` or `tools/tgdocs/tgdocs where packages/InputDataUI/Sources/InputDataUI/LoomScreenRegistry.swift:86` with your symbol or location. Compare the source at the reported revision.
3. Reproduce the crash, add a regression test and verify the fix. Check [common bugs](START_HERE.md#9-common-bugs-and-how-to-avoid-them) and [run the relevant checks](#check-a-change-before-committing).

## Fix a crash or bug in Swift code

Find the symbol with `tools/tgdocs/tgdocs where LoomScreenRegistry`, substituting the frame or type. Check callers, Loom documents, tests and string-based lookups before deleting code. Cover legacy fixes with a test or measurement. For engine fixes add a `LoomTests` or `LoomUITests` case. See [§7](START_HERE.md#7-testing).

## Parse untrusted bytes or add an XPC service

1. Bytes from the network, chats, files, widgets or plugins are parsed only in a sandboxed XPC helper. Extend the matching service first: `tgdocs modules xpc` and `tgdocs module ImageDecodeService` list them with their client packages.
2. A new service copies a small one (`AudioDecodeService`): `Telegram-Mac/<Name>Service/` with `main.swift`, `Info.plist` and `<Name>Service.entitlements`, an `IsolatedHelper`, a server module that calls `XPCIsolatedHelper.run`, a client on `Platform.current.isolatedService`, an XPC target in `Telegram.xcodeproj` embedded in "Embed XPC Services".
3. Give each `IsolatedOperation` input and output caps, a time limit and validators, validate every result in the app, and show a placeholder when the helper fails. Never fall back to parsing in-process.

Read: [START_HERE §10](START_HERE.md#10-untrusted-data-and-xpc-services), [engine/security.md](loom/engine/security.md). Prove: fuzz or malformed-input tests in the client package and a Release smoke run in the real app before shipping.

## Add a package

1. Only for a standalone multi-file feature. Copy `packages/PremiumUI/Package.swift` (tools 5.9, `.macOS(.v10_13)`, `exclude: ["Loom"]`, the `LoomScreensPlugin`). A package that needs Loom and LoomNative depends on `SharedCore`.
2. Declare only the modules whose symbols you use. No `*UI` package depends on another `*UI` package (only hubs and the shared components in `SHARED_COMPONENTS`); keep feature code out of the hubs.
3. Add it to the `Packages` group of `Telegram.xcodeproj` and link its product to the `Telegram` target. A hot-path package goes in `buildbox/swift-optimization.xcconfig`.
4. App-only code goes through a `<Name>Hooks` struct installed from `Telegram-Mac/packages-integration/hooks/` (see "Reach app-only code from a package").

Read: [AGENTS.md](../AGENTS.md) "Adding a feature" and "Dependencies", [ARCHITECTURE.md](ARCHITECTURE.md). Check with `python3 -B tools/lint-deps` (next recipe).

## Add, remove or break a dependency

1. **Before adding one**, ask whether the code belongs in your package at all. `tgdocs module <Name>` shows the module's kind (hub, screens, library, xpc) and its dependents. A screen package never depends on another screen package, a hub never depends on a feature, and foundation (`FoundationUtils`, `Strings`, `DateUtils`, `ObjcUtils`) and `*XPC` packages never pull in UI.
2. **Declare only what a source file imports.** A manifest with a `deps` array takes one tuple `("Name", "../Name")`. Other manifests take `.package(name: "Name", path: "../Name")` plus `.product(name: "Name", package: "Name")` in the target that imports it. Modules inside `SharedCore` (LoomNative, TelegramCore, Postbox, SwiftSignalKit, ColorPalette, Localization, ...) come through `SharedCore`: declare `SharedCore`, never the member.
3. **Run `python3 -B tools/lint-deps`.** A new edge to anything other than a hub, `SharedCore`, Loom or a module the target already reaches fails until `tools/lint-deps.allow.json` has `"Target -> Product": "<one-line reason>"`. The reason says what the target uses and why it can't go through a hook. An import you don't declare fails too: declare the module it names (or `SharedCore` for its members) or drop the import.
4. **Removing one:** delete the imports, run `python3 -B tools/lint-deps --fix-unused` (it edits literal entries only and prints the diff), then `--update-baseline` to drop the debt you fixed. It never removes C libraries or submodule packages (they may be there only for linking); a declaration kept only for linking needs an allow entry with that reason. Prove the removal with the package's tests or one Debug app build.
5. **Breaking a dependency on another feature** instead of adding it:
   - To show its screen: `LoomScreens.open("<id>", context:, presentation:)` from Swift, `navigate.<x>()` or `ui.open("<id>")` from a document.
   - To call into it, use a `<Name>Hooks` struct in your package (next recipe), an app action (`AppActions.perform`), or a shared hook or typed action in `FeatureNavigation`.
   - To share a type: move it down into a small library package that both can import, not into a hub.

Debt that existed when the rules arrived is listed in `tools/lint-deps.baseline.json`; `--all` prints it. `--update-baseline` only ever shrinks it, and `--update-baseline --accept-new` (new debt) needs the owner's review. `--json` gives the full report.

Read: [AGENTS.md](../AGENTS.md) "Dependencies". Prove: `python3 -B tools/lint-deps --ci` prints `deps ok` (CI runs the same command).

## Remove Postbox from a package

The app talks to our backend (`packages/TelegramCoreBackend`), the backend talks to `TelegramEngine` in TelegramCore, and only TelegramCore knows Postbox.

1. `python3 -B tools/lint-postbox packages/<Name>` lists the files. Delete `import Postbox` where nothing needs it.
2. Replace the names of Postbox types by TelegramCore's. `EnginePeer.Id`, `EngineMessage.Id`, `EngineMessage.Index` and `EngineMedia.Id` are the same types as `PeerId`, `MessageId`, `MessageIndex` and `MediaId`, so callers don't change. `EnginePeer`, `EngineMessage` and `EngineMedia` replace the protocols and classes `Peer`, `Message` and `Media`: change the function and all its callers, and don't wrap and unwrap (`_asPeer()`) at every step.
3. Replace each `postbox.transaction`, `postbox.combinedView`, `PeerView`, `CachedPeerData` and `MediaBox` call by a function of `TelegramEngineBackend`. Search it first with `tools/tgdocs/tgdocs where`. If it is missing, add it there for all callers, written with `TelegramEngine`, never with `account.postbox`. If `TelegramEngine` lacks the read or write, say so in the task: it belongs in telegram-ios.
4. Don't re-export Postbox, hide it behind a `typealias` or move the file to another package.
5. A list or a chat must not get slower: no conversion of whole message lists on each update. Measure when you touch one.

Prove: the package's tests, the pages it shows in the full app, `python3 -B tools/lint-postbox --ci`, then `--update-baseline`, which only lowers the numbers.

## Reach app-only code from a package (hooks and app actions)

- **Hooks:** declare `public struct <Name>Hooks` with closures in the package and a static `install`/`shared`; install it in `packages/AppWiring`, so that it works on Linux and Windows too. When it names a package that does not compile for Linux yet, install it from `Telegram-Mac/packages-integration/hooks/<Name>HooksInstall.swift`, called at launch, and move it when that package does. `tgdocs where <Name>Hooks` shows the struct and its installer.
- **App actions:** for one call, declare a key in the package (`static var featureVerb: AppAction<Void, Void> { .init("feature.verb") }` in an `AppAction` extension) and register the handler in `Telegram-Mac/packages-integration/hooks/AppActionsInstall.swift` with `AppActions.register(.featureVerb)`. Call sites use `AppActions.perform(.featureVerb, context)` with a fallback.
- Never import another screen package, `AccountContext` or app singletons from a package.

Read: [screens/registry.md](loom/screens/registry.md) "App actions", [AGENTS.md](../AGENTS.md) "Adding a feature".

## Open another feature's screen

Use an existing `navigate.*` action or `ui.open("settings.aitools", [:], "modal")` with the registered ID from Loom. In Swift call `LoomScreens.open` as in [START_HERE §5](START_HERE.md#5-creating-a-new-screen). Keep feature packages independent. See the [registry](loom/screens/registry.md) for arguments and results.

## Use Rust in the app
1. A module in Rust is a crate in `rust/` without outside packages and without `unsafe`. `rust/app` is the only crate that becomes a library of the app: it depends on `packages/Loom/rust/bridge`, so Loom's own Rust comes with it, and on each crate the app uses.
2. To call a crate from Swift, add a small adapter in `rust/app/src/<name>.rs` that exports its functions with `loom_bridge::border!`, a line in `packages/TelegramRust/Sources/CTelegramRust/telegram_rust.h`, and `import TelegramRust` in the package. `answer.bytes` reads and frees an answer. The adapter checks every size it is given: a wrong one is a refusal, never a panic.
3. **One Rust library in each program.** On the Mac this is `Contents/Frameworks/libloom_bridge.dylib`. It is a shared library because the frameworks and the app need the same copy, and because the static Rust libraries of the wallet, the network, speech and widgets end the program at a panic that ours has to catch. On Linux and Windows `rust/window` puts the same crates into `loom_gpui`, on Android `packages/TelegramHost/Android/window` puts them into `loomhost`. Never link a crate in another way; `buildbox/rust-library-check.sh <app>` finds a second copy.
4. `rust/app/build.sh [arm64 x86_64]` builds the library into `rust/app/build`, which Git ignores. Xcode does this as the first step of the target `Telegram`; `fw`, `tools/tgtest` and `tools/loom/loom` do it before they build. Before a plain `swift test` of a package run it yourself.

A Mac needs `rustup` with the toolchain of `rust/rust-toolchain.toml` and, for a universal app, `rustup target add aarch64-apple-darwin x86_64-apple-darwin`.

## Run a package's tests

Use `tools/tgdocs/tgdocs module ChatUI` with the package name to find test classes. Apply [START_HERE §7](START_HERE.md#7-testing) to choose the suite.

- Use `tools/tgtest FrozenAccountFlowTests` with the relevant Swift package test class. To run the whole package use `tools/tgtest --package packages/<Name>`.
- For Xcode suites prepare the [native build inputs](../INSTALL.md) at the current pins. Run one suite at a time using the package test script, as in [ChatUI](START_HERE.md#proving-a-history-fix).
- For the portable parser suites on Linux run `tools/test-linux-parsers`. On Windows run `python tools/test-linux-parsers`. To cover another suite add one entry to its `SUITES` list. For the `cargo test` of a Rust crate the entry names the folder in `rust/` as `"crate"` instead of a `"package"`. Suites run optimized and one test at a time, because the parsers have time limits. A suite that is slow to build and has no time limits can set `"optimized": False`. `IsolatedProcessTests` starts real sandboxed helpers; on Windows run it from the logged-on desktop, because over SSH there is none and it skips.
- To check that a package builds whole on Linux run `tools/test-linux-packages <Name>` with a Linux toolchain or a container in `--prefix`. The Rust bridge builds on the host by default. To build it inside the Linux prefix, also pass `--bridge-in-prefix` and provide Bash, Cargo, and the inputs for an offline Rust build there. When it builds, add it to `tools/test-linux-packages.json`; that list only grows. A package that needs the Telegram engine goes under `engine` there: set `TELEGRAM_ENGINE` as [the engine's README](../tools/engine/README.md#stage) says to build it. A package that is made for one system only stays in its list and is named with that system under `only`; the other system leaves it out. On a Mac `LOOM_PORTABLE=1 swift package --package-path packages/<Name> describe` shows the same targets as Linux.
- `LiveCaptions` has a helper that needs the Rust library of `core-xprojects/tinyasr/build.sh`; without it Linux and Windows build only the client. Run `git submodule update --init submodules/tinyasr`, check out `submodules/telegram-ios` with `mtproto-engine` as for the [engine](../tools/engine/README.md#stage), because the script reads the Rust version there, and start the script, on Windows in Git Bash. If you built the package before, SwiftPM still leaves the helper out; run `swift package --package-path packages/LiveCaptions purge-cache` and touch its `Package.swift` then. With the library in place `tools/test-linux-parsers` needs `LOOM_PORTABLE=1`.
- On Linux and Windows `OnDeviceSpeech` links the speech library once `core-xprojects/speech-native/speech-native/build.sh third-party/speech-native core-xprojects/speech-native/build` has run, which `packages/TelegramHost/build.py` does by itself; without it the package compiles without recognition. Its test with a public recording needs `en-ru-uk.tzf`, `silero_vad.onnx` and `tinylid.bin`, unpacked from the `models` folder of `submodules/tinyasr` (GPL-3.0-or-later), and `en-jfk.f32`, which is `samples/jfk.wav` of whisper.cpp as 16 kHz mono little-endian 32-bit floats without a header. Put them into a folder outside the checkout and name it in `ON_DEVICE_SPEECH_CORPUS`. The speech tests of `TelegramHost` read the same recording as `en-jfk.ogg`, made with `ffmpeg -i jfk.wav -c:a libopus en-jfk.ogg`. Without the variable or the recording the tests are skipped; with the recording but without a model they fail.
- `MediaDecodeXPC` and `CallsMediaIsolation` have helpers that read films and sounds with our own FFmpeg. Build it once on Linux as in [Only FFmpeg](../core-xprojects/calls/README.md#only-ffmpeg); without it they have only the side of the app. `CallAudioService` and `CallVideoService` in `CallsMediaIsolation` need the whole [call library](../core-xprojects/calls/README.md): name its folder in `CLIENT_CALLS_LIBRARY`, which `packages/TelegramHost/build.py` does by itself.
- For markup alone check live day and night shots and skip test runs.

## Check ChatHistoryPosition and Loom on Linux

For [#729](https://github.com/TelegramMessenger/telegram-macos/issues/729), start at the root of a fresh `loom` checkout with Git and a Linux Swift toolchain. Skip the app quickstart, signing and framework setup. The recipe sets Loom's public HTTPS URL in this checkout's local Git config so no GitHub SSH key is needed. The update still checks out the pinned revision and leaves `.gitmodules` unchanged.

```bash
(
    set -e
    git config --local submodule.packages/Loom.url https://github.com/TelegramMessenger/Loom.git
    git submodule update --init --depth 1 -- packages/Loom
    logs=$(mktemp -d)
    echo "Logs in $logs"
    git rev-parse HEAD
    git submodule status packages/Loom
    swift --version
    status=0
    for package in ChatHistoryPosition Loom; do
        for step in build test; do
            log="$logs/$package-$step.log"
            if swift "$step" --package-path "packages/$package" >"$log" 2>&1; then
                echo "PASS $package $step"
            else
                echo "FAIL $package $step ($log)"
                status=1
                break
            fi
        done
    done
    exit "$status"
)
```

Four passes mean both packages built and passed their tests. If the first build fails, the loop skips its tests and still checks Loom. The logs stay in the printed directory. The subshell returns a nonzero status if any step failed. Report both revisions, the Swift version and target, and the first error from each failed log. Check logs for private paths before sharing.

## Compile the packages for Linux

`tools/lint-portable` counts imports, and the Apple type names that reach a package without one, through the re-exports of LoomUI, LoomAppKit and PlatformMac (`CGImage`, `CGColor`, `NSView`, the `TextRun` aliases); the census is per file and only goes down, and `--all --package <Name>` lists the files. `tools/lint-linux` compiles every module of `packages/` for Linux in dependency order, on a Mac too. It checks declarations and function bodies and stops before machine code and linking, so it doesn't replace the tests in `tools/test-linux-parsers`.

1. On a Mac install Swift 6.2.3 and its static Linux SDK from [swift.org](https://www.swift.org/install/) into `~/Library/Developer/Toolchains` and `~/Library/org.swift.swiftpm/swift-sdks`. `LINUX_SWIFT_TOOLCHAIN` and `LINUX_SWIFT_SDK` name other folders. On Linux it uses the `swiftc` on `PATH`.
2. Stage the engine once: `python3 -B tools/engine/stage.py <folder>` needs Python 3.10. Its TelegramCore, Postbox and SwiftSignalKit stand in for the submodules. Pass `--engine <folder>` or set `LINUX_ENGINE_TREE`. Without it the modules that need them are skipped.
3. Run `python3 -B tools/lint-linux <Package>` for the errors of one package, or `--all` for every module with its first errors or the modules that block it. The first full run takes a few minutes; later ones compile only what changed.
4. Fix a module by its own errors first. Make a dependency on Mac code conditional in `Package.swift` with `.when(platforms: [.macOS])`, move the Mac part behind `Platform.current` or a Loom protocol, and use `#if os(macOS)` only inside a function that hands over native views. When the classes that differ need the types of the package itself, keep them in `Sources/Mac` and `Sources/Portable` and exclude one of the two in `Package.swift`; the check reads `Portable`. Such a pair holds only the last step to the platform, never a second version of a class, and `lint-platform-gates` asks for a reason for every new file in a `Portable` folder that the Mac build leaves out.
5. Record what passes with `python3 -B tools/lint-linux --update-baseline`. It adds modules to `tools/lint-linux.baseline.json` and removes only deleted ones. `--ci` fails when a recorded module stops compiling.
6. A module that is itself the Mac side, such as an XPC service, goes into `tools/lint-linux.allow.json` under `mac_only` with a reason that names the portable part. It doesn't count towards its package, and a module that needs it on Linux still fails. `PlatformMac` is Mac only by definition. A prebuilt native library that also builds for Linux goes under `linux_libraries`; the check then reads its C headers and doesn't link it.

To build one of these packages with SwiftPM on Linux or Windows, set `TELEGRAM_ENGINE` to the same folder, as [its README](../tools/engine/README.md#stage) shows.

The static SDK has no kernel headers, so the sandbox code of `PlatformIsolation` is compiled only on Linux itself.

## Check a change before committing

1. Review [AGENTS.md](../AGENTS.md) and [START_HERE §7](START_HERE.md#7-testing). For Swift run `tools/tgcheck --changed` against an existing Debug build. Add `--base origin/beta` to include committed changes or `--flavour release` for beta, stable and App Store conditions. Check new API uses with `tools/tgcheck --1013 <package>`.
2. For UI run `python3 -B tools/lint-skin-coverage --ci` and `python3 -B tools/lint-skin-branches --ci`. Fix new raw uses even on warnings. Run `python3 -B skins/pack.py skins/<skin> --check` for each changed skin and `tools/skins/verify` for shared contract or skin changes. Check both themes before updating references.
3. For Swift run `python3 -B tools/lint-swift-size --ci`, `python3 -B tools/lint-platform --ci`, `python3 -B tools/lint-portable --ci`, `python3 -B tools/lint-platform-gates --ci` and `tools/lint-native-ui --ci --base origin/beta`. Check [screen libraries](#shrink-a-screen-library) with `python3 -B tools/lint-libraries --ci`.
4. Run `tools/tgprecommit` for staged files or, with nothing staged, uncommitted changes. Use `tools/tgprecommit --base origin/beta` for the branch. Review failures and skips. Add `--run-tests` to run supported tests. Run listed Xcode suites separately.

The [agent commands](../.claude/commands/) include `/check`, `/land`, `/port-from-ios`, `/fix-crash`, `/add-setting`, `/create-controller`, `/loom-ui` and `/localization`.

## Migrate a platform service call
The input monitor is the worked example: a feature keeps a `PlatformObservation` and cancels it when tracking ends. Layer rules: [platform services](ARCHITECTURE.md#platform-services).

1. Locate the protocol with `tools/tgdocs/tgdocs where PlatformInput`. It is declared in [PlatformApplication.swift](../packages/PlatformServices/Sources/PlatformServices/PlatformApplication.swift); `monitorLocal` returns `PlatformObservation?`, and [HeadlessPlatform.swift](../packages/PlatformServices/Sources/PlatformServices/HeadlessPlatform.swift) returns `nil`.
2. Follow a call. [AltTabSwitcherController.swift](../packages/ChatListUI/Sources/ChatListUI/QuickSwitcher/AltTabSwitcherController.swift) starts `Platform.current.input.monitorLocal` and cancels the observation in `stopInput()`. [MacInput.swift](../packages/PlatformMac/Sources/PlatformMac/MacInput.swift) wraps the native token in `EventMonitor`, whose `cancel()` removes the monitor once.
3. Test cancellation without a window: `swift test --package-path packages/PlatformServices --filter testObservationCancelsOnce` runs the case in [PlatformRegistryTests.swift](../packages/PlatformServices/Tests/PlatformServicesTests/PlatformRegistryTests.swift).
4. Compare the scoped counts before and after with `python3 -B tools/lint-platform --all --service input`, then run the full scan with `python3 -B tools/lint-platform --ci`. Feature code calls `Platform.current.input`; only PlatformMac touches the native API.

A finished migration prints:

```
    input (input state, event posting and monitors)                     0        0
platform api: 0 uses outside PlatformMac (ceiling 0)
platform ok
```

## Use tgdocs as tools (MCP)

`tools/tgdocs/tgdocs_mcp.py` is a stdio MCP server with the tools `search`, `show`, `how`, `module`, `modules`, `where` and `ios`. It keeps the index loaded between calls and reloads it when the docs or packages change.

- **Claude Code:** `.mcp.json` at the repository root registers it; approve the `tgdocs` server once when Claude Code asks (or in `/mcp`). The tools appear as `mcp__tgdocs__search` and so on.
- **Codex CLI:** add to `~/.codex/config.toml`: `[mcp_servers.tgdocs]` with `command = "python3"` and `args = ["-B", "<checkout>/tools/tgdocs/tgdocs_mcp.py"]`. On Windows use `command = "python"`: `python3` there is usually a link to the Microsoft Store.
- **Dictator or any MCP client:** launch `python3 -B tools/tgdocs/tgdocs_mcp.py` from the checkout and speak newline-delimited JSON-RPC on stdio.

The command line (`tools/tgdocs/tgdocs <command>`) gives the same answers; the server saves the process start and index load per call.

## Test a screen

1. Use the [screen driver](loom/tools/dev-inspector.md#screen-driver) first. Run `tools/loom/loom drive settings.privacy.selective --case photo`.
2. Repeat with `--steps '[{"press":"nobody"}]'`. Check the state changes, mock calls and visible differences. Use ids or role and text. Never click coordinates.
3. Repeat the request after editing. Use day and night screenshots for appearance only. Put lasting assertions into the document's tests.

## Write a flow test for a screen

1. For changes to the interface between Loom and Swift follow [FrozenAccountFlowTests.swift](../packages/LoomTelegram/Tests/LoomTelegramTests/FrozenAccountFlowTests.swift). Compile the real document with `LoomTelegramLibraries.registry()` at `.app` trust. Stub the relevant sources and actions in the test.
2. Activate sources, flush updates, trigger handlers and assert state and calls. Give lazy lists a viewport before looking up IDs.
3. Run `tools/tgtest FrozenAccountFlowTests` with your test class. For markup alone use [live review](START_HERE.md#4-fixing-a-ui-bug).

## Profile scrolling or a slow screen

| Workload | Command from the repository root |
|---|---|
| [Offline chat with live albums, reactions and counters](stress-chat.md) | `tools/stress-chat/stress-chat open --hard` |

1. Measure in Release builds, never Debug, on an isolated run (`TG_ISOLATED_PROFILE=<name>`).
2. Record a Time Profiler trace (`xcrun xctrace record --template 'Time Profiler' --output <scratchpad>/x.trace --attach <pid>`) and inspect what runs under `CA::Transaction::commit()`.
3. Read [engine/optimization-backlog.md](loom/engine/optimization-backlog.md) before trying an idea: rejected ones (Metal rendering, flattened rows) are listed with numbers.
4. Prove the gain with `tools/arena/arena duel --base <other checkout> <bench>`: it builds both in Release and compares time, energy, instructions, memory and day and night pictures. `tools/arena/arena list` names the benches, for example `every-screen` and `chat-open-history`. Records and rounds: `packages/Loom/tools/arena/README.md`.

Read: [START_HERE §8](START_HERE.md#8-performance-rules), [engine/performance.md](loom/engine/performance.md).

## Find a memory leak or growth

1. Run the app with `TG_ISOLATED_PROFILE=<name>`, capture `leaks <pid> --outputGraph=<file>.memgraph` and `footprint <pid>` before and after opening and closing the screen, and compare snapshots.
2. Typical causes: strong captures in signals, observers and timers never removed, unbounded caches ([swift/MemoryAndLifetimes.md](swift/MemoryAndLifetimes.md)).

## Add a message kind to the chat history

Extend the closest `ChatCompact*Item` factory or add a `ChatHistoryMessageRow`, add it to `prepareEntries` before the service and fallback steps, route it in `compactCandidate`, reuse a drawn `chat.history.drawn.*` component, add unit/snapshot tests in `ChatUITests`, and verify day and night shots with `tools/tgdev/tgdev shot` in an isolated Debug app (`TG_ISOLATED_PROFILE=<name>`).

Read: [START_HERE §2](START_HERE.md#2-chat-history-and-message-bubbles). Module: `tgdocs module ChatUI`.

## Change the Loom engine

1. Engine code is the `packages/Loom` submodule (`TelegramMessenger/Loom`). Commit inside it on a branch, push there, then stage `git add -- packages/Loom` in Telegram and commit the gitlink.
2. Cover every engine fix with a `LoomTests` or `LoomUITests` case. Document any shared behavior change.

Read: [docs/loom/README.md](loom/README.md), [engine/architecture.md](loom/engine/architecture.md), [START_HERE §11](START_HERE.md#11-landing).

## Change Dictator (the agent harness)

`tools/agent-harness` is the `TelegramMessenger/Dictator` submodule. Run `git submodule update --init --recursive -- tools/agent-harness`, commit inside it, push to Dictator's `main`, then stage `git add -- tools/agent-harness` and commit the gitlink. Its `CONTRIBUTING.md` maps each kind of change to the file and test (`tgdocs search "<words>"` covers Dictator's docs; `tgdocs module Dictator`).

## Add a plugin permission or capability

1. Grants are declared in the plugin manifest and shown on the install sheet; `plugin.request("<grant>")` asks at run time from a foreground action.
2. Telegram reads need the matching `*.read` grant; writes go through app-rendered confirmation sheets.
3. Plugins are source-only `.loom`, compiled in `LoomCompileService` at `user` or `untrusted` trust. Never accept external `.loomb`.

Read: [plugins/permissions.md](loom/plugins/permissions.md), [plugins/manifest.md](loom/plugins/manifest.md), [plugins/README.md](loom/plugins/README.md), [engine/security.md](loom/engine/security.md). Module: `tgdocs module LoomPlugins`.

## Add an analytics event or screen

1. The registry is `docs/analytics/events.yaml`; names follow [analytics/RULES.md](analytics/RULES.md).
2. Run `python3 docs/analytics/tools/tg_events.py lint` and `gen`; a Loom screen names itself with `meta analytics = "<screen>"`.

Read: [analytics/README.md](analytics/README.md), [analytics/IMPLEMENTING.md](analytics/IMPLEMENTING.md). Module: `tgdocs module AppAnalytics`.

## Add an icon or image for a Loom screen

Look for an existing theme icon and pass it through the appropriate skin contract. For a missing visual follow [START_HERE §5](START_HERE.md#5-creating-a-new-screen). Keep drawing, color and image modifiers in the shared component. Verify the result in both themes.

## Check macOS 10.13 availability

Local builds use `MACOSX_DEPLOYMENT_TARGET=12.0`, so they don't prove availability. `tools/tgcheck --1013 <package, target or file>...` runs the CI-equivalent build below for the targets you name or touched. Reproduce CI with the Command Line Tools toolchain in the package folder: `DEVELOPER_DIR=/Library/Developer/CommandLineTools xcrun swift build --target <T> --triple x86_64-apple-macosx10.13 --scratch-path <scratchpad>/<pkg>-1013`. Gate newer APIs with `#available` and a fallback; never "fix" a deprecation warning by switching to a newer API.

Read: [START_HERE §7](START_HERE.md#7-testing) "App builds", [XCODE27.md](../XCODE27.md).

## Land a change

1. Inspect the branch and diff. Run `tools/tgprecommit --base origin/beta` with the intended base and complete the [relevant checks](#check-a-change-before-committing).
2. Stage and commit only your paths. Follow [START_HERE §11](START_HERE.md#11-landing) for author, time zone, message and gitlink checks. Exclude compiled screens and skin archives.
3. Report the commit and verification. Push only when explicitly requested. Never force-push. Follow [Shipping a beta](SHIPPING_BETA.md) for releases.

## Ship a beta

Follow [SHIPPING_BETA.md](SHIPPING_BETA.md): bump the build number with a `Changelog:`, show the notes from `python3 -I buildbox/beta-notes.py .` to the owner and push `beta` only after they confirm. A push that only edits `.loom` screens ships as a Loom update without an app build.

## Show a design mockup in the Debug app

Read [tools/mockups.md](loom/tools/mockups.md): mockups are Loom documents with fake data (`import mock`), opened and shot with `tools/tgdev/tgdev`.

## Drive the running Debug app

Start Debug with a dedicated `TG_ISOLATED_PROFILE`, enable [Dev Inspector](loom/tools/dev-inspector.md) and use the same profile in the shell. Run `tools/tgdev/tgdev screens`, `tools/tgdev/tgdev windows` and `tools/tgdev/tgdev shot --window <id> -o <file>.png`. Enable Allow Input only for interaction.

## Model a lifecycle or state machine

Start/stop, request/response, retry, timers, calls, recording, playback and payments follow the patterns in [STATE_MACHINES.md](STATE_MACHINES.md); UI state with SwiftSignalKit is in [swift/StateWithSignals.md](swift/StateWithSignals.md), and subscriptions and lifetimes in [swift/MemoryAndLifetimes.md](swift/MemoryAndLifetimes.md).

## Design a new or changed UI

Read [design/guidelines.md](loom/design/guidelines.md) first: what good and bad UI look like here (layout, motion, glass), the anti-patterns with fixes, and the self-review checklist to run on day and night shots before showing UI to a person. Start from the closest recipe in [design/snippets.md](loom/design/snippets.md). `loom docs design` prints the measured tokens and compiled snippets; [design/README.md](loom/design/README.md) covers modal anatomy, settings pages, empty states, colours and spacing. Compose prelude components and skin contracts as in [START_HERE §5](START_HERE.md#5-creating-a-new-screen).

## Find the code behind something

`tgdocs where "<visible text>"`, `tgdocs where <screen.id>`, `tgdocs where <lib.function>`, `tgdocs where <Type>`, `tgdocs where <prefix>:`. The iOS implementation of a feature and its macOS counterpart: `tgdocs ios "<feature, key or iOS type>"`. The full guide is [FINDING_CODE.md](FINDING_CODE.md).

## Avoid the common bugs

The symptom → cause → rule list is [START_HERE §9](START_HERE.md#9-common-bugs-and-how-to-avoid-them): hosted views outside a window, missing height notes, CA commits split across transactions, "unused" code with side effects, 10.13 availability, stale string accessors, guessed modifiers, symlinked gitlinks, background deinit, lazy rows in tests, union merges and pushing on failing tests.
