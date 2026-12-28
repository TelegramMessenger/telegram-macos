# Debug build speed

This doc coordinates the work on incremental Debug build speed: how we measure it, which changes have helped and who is working on which packages. The goal is a fast edit-build-run loop. App behaviour must not change at all, so every change here is a pure move, a narrower access level or a dependency replaced by a hook.

Read first: [AGENTS.md](../AGENTS.md), [START_HERE](START_HERE.md), [ARCHITECTURE](ARCHITECTURE.md) and [HOW_TO: Add, remove or break a dependency](HOW_TO.md#add-remove-or-break-a-dependency). `python3 -B tools/lint-deps` checks the package graph, and `python3 -B tools/tgcheck --changed` typechecks the targets you touched in seconds.


## 1. How to measure

Measure on the same machine, with the same Debug build command and the same DerivedData folder every time, starting from a warm build (run the command once and let it finish before the first measurement):

```
../loom-ui-refactoring/tools/buildlock.sh scripts/xcodebuild-debug.sh \
  -destination 'platform=macOS,arch=arm64' -derivedDataPath <DD> \
  MACOSX_DEPLOYMENT_TARGET=12.0 -showBuildTimingSummary build
```

`python3 -I tools/build-speed/measure.py <scenario> [<module>] --dd <DD> --out <folder>` does one measurement: it makes the scenario's edit, builds, undoes the edit and builds again (a second sample that leaves the tree warm), and appends both results to `<folder>/results.jsonl`. It reads every number from the build log:

| Number | Where it comes from |
|---|---|
| Wall time | The xcodebuild run, from start to `** BUILD SUCCEEDED **`. |
| Swift files compiled | Distinct files in `SwiftCompile normal arm64 /path/File.swift (in target ...)` lines, also per target. Don't count `.o` files by modification time: the compiler leaves an unchanged object file alone, so a build that recompiled 2,485 files rewrote only a handful. |
| Modules rebuilt | Targets with a `SwiftEmitModule` step. |
| Targets relinked | `Ld` steps: the packages' prelinked `<Name>.o`, the `SharedCore` framework, the app and its services. |
| Where the time goes | The `-showBuildTimingSummary` table at the end of the log (`SwiftCompile`, `SwiftDriver`, `SwiftEmitModule`, `Ld`, `PhaseScriptExecution`, ...). |

On Linux and Windows the same tool measures `packages/TelegramHost/build.py --only-app`, the way from a change to an app that can be started: `python3 -B tools/build-speed/measure.py <scenario> [<module>] --engine <folder> --out <folder> --runs 3`. Build once without `--only-app` before it, so that the helper programs are there. The files, modules and links come from the steps that SwiftPM prints; it prints no table of times. `--runs` works on the Mac too and prints the median and the range. Scenario f ends there before SwiftPM starts ([how](../packages/TelegramHost/README.md#build-and-run)); remove `last-build.json` from the build folder before each run to see what a build with work to do pays for planning.

On Linux and Windows, omit `--out` to keep logs and `results.jsonl` in `packages/TelegramHost/.build/measurements`. For a different location, choose a folder outside the checkout and the staged engine. Opening a log among the sources makes even a no-op build see a change. On the Mac the default is still the current folder.

Run a no-op build until it compiles nothing before the first measurement. After a change to compiler flags, the SDK or the project files, Xcode rebuilds the precompiled Clang modules and the C files that use them over several builds (157, 56, 32, 6, then 0 modules in one run); measurements taken during that ripple are wrong.

To measure a package without building the app, `--xcode-package NAME` runs the Debug scheme `NAME` in the package directory. Use a probe in its dependency graph and a separate DerivedData folder. For example, to compare two edits to the same file in `LoomCore`:

```sh
measure() {
    SWIFT_DETERMINISTIC_HASHING=1 python3 -I tools/build-speed/measure.py "$@" --xcode-package LoomWidgets --dd "$dd" --out "$out"
}
dd=$(mktemp -d)
out=$(mktemp -d)
measure noop --label warm
measure noop
for edit in body public; do
    measure "$edit" core --runs 3 --site packages/Loom/Sources/LoomCore/ShaderProgram/ShaderProgramCPU.swift '    private func start(_ active: UInt32) {'
done
```

The scenarios:

| | Edit | What it shows |
|---|---|---|
| a | The body of a `private` function in a hub (`LoomNative`, `TelegramTheme`, `TelegramUtils`, `InputDataUI`, `SharedCore`) | Whether a change that can't affect other modules still rebuilds them |
| b | A new `public` declaration in the same hub file | The cost of a hub's interface change: every module that imports it, directly or through `SharedCore` |
| c | A private function body in a big feature package (`ChatUI`, `ChatListUI`, `SettingsUI`, `StarsUI`) | The normal feature-work loop |
| d | One `.loom` screen (whitespace in a document) | The screen build plugin and what it reruns. A running Debug app reloads `.loom` changes live without any build |
| e | `Telegram-Mac/en.lproj/Localizable.strings` (one new key, written as UTF-16) | The strings and resource phases. The running Debug app reloads English strings live |
| f | Nothing (no-op rebuild) | The fixed cost of every build: planning, scripts that always run, signing, relinks |

Write every result in section 4 with the date, the commit, the scenario and all four numbers.

To see why a target recompiles a file, add `-driver-show-incremental` to that target's Debug `OTHER_SWIFT_FLAGS` for one local build (never commit it; restore the project file afterwards). The build log then traces each queued file, for example `interface of source file PeerInfoUI -> interface of top-level name '+' -> implementation of source file AccountContext`. Group those traces by their middle node to find the declarations that drag the most files in. `swift-dependency-tool` is not in the Xcode 27 toolchain.

Use the same [Debug launcher](../scripts/xcodebuild-debug.sh) for warm-up and timed builds. SwiftPM includes environment variables in its manifest cache key. Changing only `CODEX_TOOL_CALL_ID` made Xcode reevaluate all 172 manifests and rebuild the description. The launcher drops that per-command ID and sets `SWIFT_DETERMINISTIC_HASHING=1` for the build process so that Swift collection order stays repeatable when Xcode processes the two TelegramTheme plugin targets. It leaves the environment inputs used by Loom and twidget intact. It does not set app runtime variables or change the Release scheme.

The launcher fixes the workspace, scheme and Debug configuration and passes `-skipPackagePluginValidation`. Keep the measurement command above for comparisons. For normal builds the [app recipe](START_HERE.md#7-testing) also passes `-disableAutomaticPackageResolution`. Use `-showBuildTimingSummary` for task counts and the activity logs in `<DD>/Logs/Package` and `<DD>/Logs/Build` for package and planning time.

Release builds turn off explicitly built Swift modules (`SWIFT_ENABLE_EXPLICIT_MODULES = NO` in `buildbox/swift-optimization.xcconfig`). With them, each whole-module compile spends about 3 CPU-seconds in `SwiftDriver` planning its Clang modules (1,868 CPU-seconds over 590 tasks); without them it is under 120. A clean Release build then used about 10% less CPU: 12,010 and 12,484 CPU-seconds (547 and 490 s) with them, 10,848 to 11,621 (439 to 520 s) without, on 2026-12-11. Debug keeps them: without them a `TelegramUtils` interface change took 145 to 163 s instead of 121 to 139 s. Compilation caching needs explicit modules, so `TELEGRAM_COMPILATION_CACHE=YES` turns them back on.

Release builds also import CoreGraphics into every Swift module (`-import-module CoreGraphics` in the same file). A portable module that imports only Foundation can export a small function that reads a `CGPoint`, `CGSize` or `CGRect` field. The optimizer inlines it into other modules, and Swift 6.4.2 crashes there with "While deserializing SIL function" when the reader has CoreGraphics loaded and the exporter had not. Debug builds don't inline across modules, so only a Release build shows it. Pass `-xcconfig buildbox/swift-optimization.xcconfig` to every local Release build. Never add a CoreGraphics import to a portable package for this. The flag can hide a missing import, so typecheck in Debug too.

The same file adds a library search path to the two build tools that compile Loom documents, `loom-screens` and `loom-plans`. Xcode 27.2 puts their frameworks next to them in an `install` build and in `PackageFrameworks` in a plain `build`; without the path they stop with "Library not loaded" and every Loom resource folder is missing.


### Optimized Loom in a Mac Debug build

For a local Debug build with both LoomCore and LoomUI at `-O`, pass the [Loom Debug configuration](../buildbox/loom-debug.xcconfig) to the launcher. Set `DD` to your usual DerivedData folder.

```sh
scripts/xcodebuild-debug.sh -xcconfig buildbox/loom-debug.xcconfig \
  -destination 'platform=macOS,arch=arm64' -derivedDataPath "$DD" \
  MACOSX_DEPLOYMENT_TARGET=12.0 -showBuildTimingSummary build
```

LoomUI compiles in automatic batches. Swift can type-check and optimize several batches at once and publish the module while compilation continues. With whole-module optimization, `-num-threads` parallelizes only the LLVM stage. LoomCore keeps whole-module optimization because batching both targets increased p95 frame time in the chat-fling comparison. Other targets inherit their own settings. The first switch can rebuild dependent targets, so warm the build before timing an edit.

## 2. Patterns that work here

Each change removes one cause. Measure before and after, and say in the commit which scenario got faster or which edges went away.

- **A `<Name>Hooks` struct instead of a package dependency.** A package that needs one call into another feature declares a struct of closures (`public struct <Name>Hooks { public var openX: (...) -> Void }` with a static `current`), and `Telegram-Mac/packages-integration/hooks/` installs it at launch. The dependency edge goes away, and with it every rebuild of this package when the other one changes ([HOW_TO](HOW_TO.md#reach-app-only-code-from-a-package-hooks-and-app-actions)).
- **Cross-feature navigation.** A screen package opens another feature's screen by id (`LoomScreens.open("<id>", context:, presentation:)`, `navigate.*` or `ui.open` in a document), or through a hook or typed action in `FeatureNavigation`.
- **Moving feature code out of hubs.** Code in `TelegramUtils`, `TelegramTheme`, `InputDataUI`, `TelegramContext` or `SharedCore` that only one feature uses moves into that feature (or into a small library package when several share it; screen packages can't depend on each other). Any non-private declaration change in a hub rebuilds every module that depends on it, in full: 88 modules and 2,485 files for `TelegramUtils`. The same change in a feature package rebuilds one module. Check the hub's own files and its `*Share` twin target before moving a file.
- **Narrowing `public` to `internal` doesn't help Debug builds.** Debug compiles packages with `-enable-testing`, so internal declarations are part of the module interface too: adding an `internal let` to `TelegramUtils` rebuilt the same 88 modules and 2,485 files as a `public let` (198 s against 171 s). It still shrinks the API that other modules can depend on, but don't expect faster builds from it.
- **No hand-written `==` in a module that changes often.** The Swift driver treats every top-level name of a changed module as changed (their fingerprints are missing) and tracks top-level names without the module that declares them. Operators are top-level names, so a module that hand-writes any `==`, even as a `static func ==` inside a type and even on a `private` type, makes each of its interface changes recompile every file in every dependent target that uses `==`, whether or not it imports the module. Synthesized `Equatable` doesn't do this. Prefer synthesized conformances; for equality by id, conform to `IdentifiedEquatable` (a protocol default in its own small module supplies the `==`, as in `AlertsUI`); for any other custom equality, conform to `ValueEquatable` and move the body of `==` unchanged into `isValueEqual(to:)` (as in `ShortPeerRow`), which works for retroactive conformances too; when equality must be custom in another way, keep the type in a small module that rarely changes (`ValuesSelectorValue` moved from `InputDataUI` into `SelectorValues`: an `InputDataUI` interface change went from 2,177 to 1,482 files). See the incremental remarks with `.unsafeFlags(["-driver-show-incremental"])` on one target, in the build's xcactivitylog.
- **Splitting hotspot files by pure moves.** A big file that many edits touch recompiles whole for each one. Splitting it into files by type or extension (moves only, no logic changes) makes each edit recompile less.
- **Removing unused imports and dependencies.** `python3 -B tools/lint-deps --fix-unused` drops declared but unused dependencies, and then `--update-baseline` shrinks the recorded debt. Remove `import X` lines a file doesn't need: each one is an edge the build system has to respect.
- **Explicit types on slow expressions.** Find them with `-Xfrontend -warn-long-expression-type-checking=200` and `-warn-long-function-bodies=200` (in `OTHER_SWIFT_FLAGS` for a local run only), then give the slow literal or closure an explicit type. CI's Swift 6.2 times out on big mixed literals that local Swift handles; build them as a typed `let fields: [String: Value] = [...]` first.

What doesn't belong here: behaviour changes, edits to `packages/Loom` (the engine, its own repository), `submodules/` or `tools/agent-harness` (Dictator), feature dependencies in hubs, and new `--accept-new` lint-deps debt.

### Verifying a commit

Every commit, one cause each:
- the Debug app builds with the command in section 1;
- `python3 -B tools/lint-deps --ci` passes; a new edge needs a reason in `tools/lint-deps.allow.json`, and `--accept-new` is never used;
- `python3 -B tools/tgcheck --changed --flavour debug,release` passes;
- the touched packages' tests pass;
- `python3 -B tools/l10n gen --check` passes.

Rebase on `beta` often (`git pull --rebase origin beta`). Push with `git push -o ci.skip origin HEAD:beta`, and only while no beta pipeline is running (`glab ci list -r beta`). Never bump the build number.


## 3. Who works on what

Add a row **before** you touch a package, and remove it when you are done. Don't edit `*LoomLibrary.swift` bodies or `.loom` files without a claim here.

| Who | Packages or areas | Since |
|---|---|---|
| Build-speed agent (agy) | Decoupling in `SettingsUI`, `StarsUI`, `WebAppUI`, `StoriesUI`, `GroupCallScreenUI`, `ChatListUI`, `QRCodeUtils`, `SceneEffects`, `ChatHistoryModel`, `GalleryUI` | 2026-12-03 |
| "Library diet" agents | Moving logic from `*LoomLibrary.swift` into `.loom` documents in many screen packages | 2026-12-03 |


## 4. Measurements and wins

Baseline numbers and the result of each change, newest last.

| Date | Commit | Scenario | Wall time | Swift files | Modules | Relinked | Notes |
|---|---|---|---|---|---|---|---|
| 2026-12-03 | 529eb45c7a | f: no-op | 42 s | 0 | 0 | 0 | ~37 s planning, ~3 s scripts and signing |
| 2026-12-03 | 529eb45c7a | d: `.loom` whitespace (ChatUI) | 43 s | 0 | 0 | 0 | the plugin recompiles the screen (0.2 s) and copies the bundle |
| 2026-12-03 | 529eb45c7a | e: one new key in `Localizable.strings` | 42 s | 0 | 0 | 0 | |
| 2026-12-03 | 529eb45c7a | a: private body in `TelegramUtils` | 47 s | 1 | 1 | 4 | dependents are not rebuilt |
| 2026-12-03 | 529eb45c7a | c: private body in `ChatUI` | 52 s | 1 | 1 | 4 | 5 s of it is emitting the ChatUI module |
| 2026-12-03 | 529eb45c7a | b: new `public let` in `TelegramUtils` | 171 s | 2,485 | 88 | 4 | 747 s of SwiftCompile and 334 s of SwiftDriver CPU time; ChatUI 513 files, the app 114, WalletUI 108 |
| 2026-12-03 | 529eb45c7a | b': new `internal let` in `TelegramUtils` | 198 s | 2,485 | 88 | 4 | same as public (`-enable-testing`) |
| 2026-12-03 | ec736bc9f1 | a: private body in `TelegramTheme` | 48 s | 2 | 2 | 7 | the file is shared with `TelegramThemeShare` |
| 2026-12-03 | ec736bc9f1 | a: private body in `InputDataUI` | 48 s | 1 | 1 | 4 | |
| 2026-12-03 | ec736bc9f1 | a: private body in `LoomNative` | 45 s | 1 | 1 | 7 | |
| 2026-12-03 | ec736bc9f1 | a: body of a public function in `SharedCore` | 47 s | 1 | 1 | 7 | |
| 2026-12-03 | ec736bc9f1 | c: private body in `ChatListUI` | 46 s | 1 | 1 | 4 | |
| 2026-12-03 | ec736bc9f1 | c: private body in `SettingsUI` | 47 s | 1 | 1 | 4 | |
| 2026-12-03 | ec736bc9f1 | c: private body in `StarsUI` | 46 s | 1 | 1 | 4 | |
| 2026-12-03 | ec736bc9f1 | b: new `public let` in `TelegramTheme` | 186 s | 2,569 | 103 | 7 | the most expensive hub: ChatUI 513 files, WalletUI 106, the app 106 |
| 2026-12-04 | de78a48ebd | b: new `public let` in `LoomAppKit` | 190 s | 1,948 | 127 | 7 | was 227 s and 2,937 files; seven operators through `ValueEquatable`/`ValueComparable` |
| 2026-12-04 | 2a90059088 | b: new `public let` in `InputTextView` | 102 s | 674 | 25 | 4 | was 109 s and 1,209 files; one private `Key` `==` through `ValueEquatable` |
| 2026-12-04 | 0e135a7042 | b: new `public let` in `HTMLBubbles` | 89 s | 559 | 15 | 4 | was 98.5 s and 1,069 files; `HTMLBubbleAppearance` through `ValueEquatable` |
| 2026-12-04 | 58c2e7445a | b: new `public let` in `AvatarUI` | 105 s | 936 | 26 | 7 | was 110 s and 1,308 files; three operators through `ValueEquatable`/`ValueComparable` |
| 2026-12-04 | 6fe06e06ae | b: new `public let` in `TelegramMedia` | 130 s | 588 | 70 | 4 | was 160 s and 2,022 files; eleven `==` through `ValueEquatable` |
| 2026-12-04 | 1cf9623802 | b: new `public let` in `ThemeSettings` | 161 s | 919 | 104 | 7 | was 185 s and 2,275 files; three `==` through `ValueEquatable` |
| 2026-12-04 | aafeb9a69a | b: new `public let` in `TelegramMediaResources` | 137 s | 345 | 95 | 7 | was 178 s and 2,230 files; one `==` through `ValueEquatable` |
| 2026-12-04 | 7b4a7ba7cb | b: new `public let` in `UniqueGiftBackground` | 78 s | 64 | 20 | 4 | was 102 s and 1,103 files; one nested `==` through `ValueEquatable` |
| 2026-12-04 | ebdf8f3513 | b: new `public let` in `AudioPlayerCore` | 88 s | 504 | 17 | 4 | was 98 s and 1,071 files; four operators through `ValueEquatable`/`ValueComparable` |
| 2026-12-04 | 01c08d3ae6 | b: new `public let` in `TelegramMediaUtils` | 143 s | 1,725 | 51 | 4 | was 139 s and 1,889 files; wall time within noise; three `==` through `ValueEquatable`, one unused subclass overload deleted |
| 2026-12-04 | 9177f5f411 | b: new `public let` in `DiceCache` | 90 s | 487 | 17 | 4 | was 102 s and 1,090 files; one `==` through `ValueEquatable` |
| 2026-12-04 | 5dbb3ce53e | b: new `public let` in `OnDeviceSpeech` | 71 s | 16 | 17 | 4 | was 98 s and 974 files; one `==` through `ValueEquatable` |
| 2026-12-04 | 1c0ef0308e | b: new `public let` in `PeerInfoUI` | 59 s | 169 | 2 | 4 | was 62.7 s and 198 files; a leaf screen package, so only the app's files and its own shrink |
| 2026-12-03 | ec736bc9f1 | b: new `public let` in `InputDataUI` | 170 s | 2,177 | 79 | 4 | ChatUI 477 files, WalletUI 106, the app 99 |
| 2026-12-03 | 208287fd30 | b: new `public let` in `InputDataUI`, after it stopped declaring `==` | 153 s | 1,482 | 79 | 4 | was 170 s and 2,177 files; ChatUI 477 to 272 files, the app 99 to 84 |
| 2026-12-03 | a988495a48 | b: new `public let` in `AlertsUI` | 121 s | 1,016 | 46 | 4 | was 130 s and 1,649 files; its id-only `==` now come from `IdentifiedEquatable`; ChatUI 475 to 234 files, the app 87 to 50 |
| 2026-12-03 | a7df6dfbc6 | b: new `public let` in `PremiumUI` | 94 s | 577 | 17 | 4 | was 103 s and 1,054 files; `PremiumPeriod` compares by period through `IdentifiedEquatable` |
| 2026-12-03 | b45941ce59 | b: new `public let` in `ShortPeerRow` | 129 s | 815 | 46 | 4 | was 147 s and 1,654 files; its two `==` became `isValueEqual(to:)` through `ValueEquatable` |
| 2026-12-03 | 7ecfb112b5 | b: new `public let` in `TelegramUtils`, after it stopped declaring operators | 175 s | 2,428 | 88 | 4 | was 185 s and 2,490 files; small because its extension members on TelegramCore types also have no fingerprints |
| 2026-12-03 | bd4e1b32e3 | b: new `public let` in `InlineStickerLayer` | 139 s | 1,027 | 51 | 4 | was 149 s and 1,795 files; `InlineStickerItem.Source` through `ValueEquatable` |
| 2026-12-03 | 9d645f4ac5 | b: new `public let` in `TelegramContext` | 186 s | 1,727 | 106 | 4 | was 195 s and 2,535 files; `AccountWithInfo` and `InAppPurchaseProduct` through `ValueEquatable` |
| 2026-12-03 | 3e34363e29 | b: new `public let` in `InputView` | 136 s | 1,104 | 58 | 7 | was 158 s and 1,980 files; its `<` and two `==` through `ValueComparable` and `ValueEquatable` |
| 2026-12-03 | 84c1e3c7f6 | b: new `public let` in `ChatModeTypes` | 121 s | 936 | 43 | 4 | was 140 s and 1,649 files; seven `==` through `ValueEquatable` |
| 2026-12-04 | 28854bb101 | b: new `public let` in `ImageDecodeXPC` | 163 s | 499 | 128 | 7 | was 224 s and 2,714 files; one private nested `==` (`IdentityKey`) through `ValueEquatable` |
| 2026-12-04 | 65a69a1852 | b: new `public let` in `Localization` | 204 s | 2,971 | 122 | 7 | was 215 s and 3,009 files; small because nearly every file uses its other names |
| 2026-12-04 | b1c8d73b99 | b: new `public let` in `InAppSettings` | 201 s | 2,871 | 117 | 7 | was 212 s and 2,968 files; nine `==` through `ValueEquatable` |
| 2026-12-04 | 58c75d29c8 | b: new `public let` in `ColorPalette` | 189 s | 1,656 | 127 | 7 | was 222 s and 2,771 files; five `==` through `ValueEquatable` |
| 2026-12-04 | dc7fc09d77 | b: new `public let` in `LoomNative` | 211 s | 3,265 | 127 | 7 | was 227 s and 3,269 files; 27 operators through `ValueEquatable`/`ValueComparable` and `ColorEquality`; its AppKit extension members still cascade |
| 2026-12-04 | 0334241a12 | b: new `public let` in `TelegramTheme` | 180 s | 2,221 | 99 | 4 | was 193 s and 2,532 files; eight operators through `ValueEquatable`/`ValueComparable` |
| 2026-12-03 | a1f12fad69 | b in the moved file: new `public let` in `PeerStoryStatsSubscriptionItem.swift`, now in `PeerInfoUI` | 58 s | 115 | 2 | 4 | was 171 s, 2,485 files, 88 modules while the file lived in `TelegramUtils`; PeerInfoUI 13 files, the app 102 |
| 2026-12-03 | e0333749ef | `packages/PeerInfoUI/Tests/run-tests.sh -only-testing:PeerInfoUITests`, warm | 42 s | | | | was 55 s (71 s on the first run); the runner now passes `-disableAutomaticPackageResolution` to both of its xcodebuild runs; no-op app build 40 s to 34 s with the flag |
| 2026-12-20 | f8ff26f46d + f60fa692e8 | f, Debug launcher, distinct tool call IDs | 40.28 → 17.05 s | 0 | 0 | 0 | M6, Xcode 27.1, median of three before and six after. Same-shell baseline 18.93 s. Cold to first compile 64.35 → 64.68 s. |
| 2026-12-20 | f8ff26f46d + f60fa692e8 | c, Debug launcher, ChatController.suspendChat, distinct tool call IDs | 47.76 → 23.33 s | 1 | 1 | 4 | Same-shell baseline 23.59 s. |
| 2026-12-26 | e7faae17c | d, SwiftPM fixture with two screens sharing a nested import | no-op 3.4 → 3.5 s | 0 | 0 | 0 | Ubuntu 24.04 WSL2, Swift 6.4.4 Debug, i9-9900K (8 cores, 16 threads), 23 GiB. Three warm builds each, ranges 3.3–3.5 and 3.5–3.6 s. Neither ran `loom-screens`. Editing the import now compiles both screens instead of silently keeping two stale binaries. See `tools/build-speed/test-loom-inputs.py`. |
| 2026-12-26 | f2d38ff382 | f: no-op, Linux | 38.2 s (38.0 to 39.0) | 0 | 0 | 0 | `build.py --only-app` with `--manifest-cache none`, 3 runs; Xeon E-2388G, 10 of 16 threads |
| 2026-12-26 | f2d38ff382 | c: private body in `SettingsUI`, Linux | 41.0 s (40.8 to 42.4) | 1 | 1 | 1 | the same machine, 3 runs |
| 2026-12-26 | f2d38ff382 | d: `.loom` whitespace (ChatUI), Linux | 39.2 s (38.7 to 39.3) | 0 | 0 | 0 | the same machine, 3 runs |
| 2026-12-26 | e3c9bdc48 | b: new `public func` in `LoomCore`, the whole app on Linux, engine modules with `-disable-incremental-imports` | 345 → 335 s | | 143 | | Linux x86-64, 4 cores, 15 GB, Swift 6.4.4, `--jobs 4`. Median of four builds before (343–348 s) and after (332–346 s). `swift-build` took 9.5–9.8 GB, now 6.6–6.8 GB; its `.priors` files 483 → 266 MB. A no-op (36 s) and a private body in `SettingsUI` (40 → 42 s, within noise) don't change. A changed engine rebuilds every file of the packages that import it. |
| 2026-12-26 | e75631654 | c: trailing newline in `ChatEmptyPeerOverlay.swift`, target `TelegramStart`, Linux | 70.3 → 66.0 s | | | | ranges 70.0–71.2 and 65.3–66.1 s; type-checking `facts(width:view:)` 2.3 → 0.14 s. GitHub runner, EPYC 7763, 4 cores, 15 GB, Swift 6.4.3 Debug, four warm builds of each version, nothing else running; all the builds before the change ran first. No-op 60.5 → 60.8 s, one run each |
| 2026-12-26 | e75631654 | c: trailing newline in `MessageReadMenuItem.swift`, target `TelegramStart`, Linux | 76.4 → 73.9 s | | | | the same runner; ranges 75.9–77.2 and 72.9–74.6 s; type-checking `load()` 1.9 → 0.06 s |
| 2026-12-26 | e75631654 | c: trailing newline in `StartPages.swift`, target `TelegramStart`, Linux | 68.5 → 66.3 s | | | | the same runner; ranges 68.3–68.7 and 66.0–67.5 s; type-checking `snapshot` 1.9 → 0.31 s |
| 2026-12-26 | 996b4efc56 | `LoomWidgets` Debug: private body in `LoomCore` | 17.0 s (16.8 to 17.4) | 1 | 1 | 2 | M1 Max (10 cores, 64 GB), macOS 26.4.1, Xcode 26.6. Median of three warm edits with background VM and indexing activity. Xcode relinked `LoomCore.o` and `loom-plans` and ran the plans generator. |
| 2026-12-26 | 996b4efc56 | `LoomWidgets` Debug: new `public let` in `LoomCore` | 85.1 s (83.7 to 92.5) | 1,159 | 15 | 2 | Same setup. Swift recompiled 777 of 887 `LoomUI` files. A new `internal let` reached the same files in one run. |
| 2026-12-26 | 89cebe14c | f: no-op, Linux, `build.py` ends when nothing changed | 36.3 → 1.05 s | 0 | 0 | 0 | five runs each, ranges 36.2–36.5 and 1.05–1.12 s; with `--only-app` 36.1 → 1.1 s (36.1–36.6 and 1.0–1.2). Ubuntu 24.04.5, Swift 6.4.4 Debug, Ryzen 9 7950X, 8 of its 16 cores and 20 GiB, `--manifest-cache none` |
| 2026-12-26 | 89cebe14c | c: private body in `SettingsUI`, Linux, with the same change | 39.0 → 39.7 s | | | | the same machine, three runs each, ranges 38.5–39.2 and 39.3–40.2 s, undone 38.8 → 40.0 s: a build with work to do also reads the dates, about 1 s |
| 2026-12-26 | 9586b92d2 → dec660dec | Linux x64, helper keys after a ChatUI edit with the SwiftPM graph already read | 0.5025 → 0.3546 s | | | | [Four warm pairs](https://github.com/vezmenov/telegram-macos/actions/runs/52002543674/job/160785951300), 0.4935–0.5110 and 0.3411–0.3687 s. Ubuntu 24.04, EPYC 9V45, 4 vCPUs, 15.6 GiB. One Git listing per path cut 320 calls to 160. All 16 keys matched. Native library markers only. |
| 2026-12-26 | 9586b92d2 → dec660dec | Windows x64, same helper key check after a ChatUI edit | 3.1535 → 1.7833 s | | | | [Four warm pairs](https://github.com/vezmenov/telegram-macos/actions/runs/52002334175/job/160785268954), 3.1447–3.2322 and 1.7807–1.8049 s. Windows Server 2025, EPYC 9V74, 4 vCPUs, 16 GiB. 306 Git listings fell to 153. All 15 keys matched. |
| 2026-12-26 | fed9aec9f | Linux x64, same ChatUI edit with all 22 SwiftPM descriptions timed too | 3.423 → 3.373 s | | | | [Three warm pairs](https://github.com/vezmenov/telegram-macos/actions/runs/52006709466/job/160799274622), 3.409–3.460 and 3.304–3.396 s. Ubuntu 24.04, Swift 6.4.3, Xeon 6975P-C, 4 vCPUs, 15.3 GiB. Both versions used the parallel walk from #4486 and native file markers. Switching Loom from 42315e23e to 83b4eb2e4 changed the same 6 of 16 keys. |
| 2026-12-26 | fed9aec9f | Windows x64, same check including SwiftPM | 15.341 → 13.717 s | | | | [Three warm pairs](https://github.com/vezmenov/telegram-macos/actions/runs/52006709466/job/160799274833), 15.162–15.734 and 13.202–14.286 s. Windows Server 2025, Swift 6.4.4, Xeon 6973P-C, 4 vCPUs, 16 GiB. The same Loom update changed 5 of 15 keys in both versions. |
| 2026-12-26 | 47e1dad533 | f: no edit, full Mac app | 22.9 s (22.4–23.4) | 0 | 0 | 0 | [Three warm rounds](https://github.com/TelegramMessenger/telegram-macos/issues/4163#issuecomment-8100873238), M4 Pro (12 cores, 24 GB), macOS 27.2.1, Xcode 27.3 Debug, signing off, public iOS d97259c9d0. |
| 2026-12-26 | 47e1dad533 | c: private body in `ChatUI` | 27.4 s (26.9–28.1) | 1 | 1 | 3 | Same rounds. Each edit linked the package object, `Telegram.debug.dylib` and `Telegram`. |
| 2026-12-26 | 47e1dad533 | c: private body in `ChatListUI` | 27.2 s (26.7–28.0) | 1 | 1 | 3 | Same rounds. |
| 2026-12-26 | 47e1dad533 | c: private body in `SettingsUI` | 27.3 s (25.2–28.5) | 1 | 1 | 3 | Same rounds. |
| 2026-12-26 | 47e1dad533 | Check SharedCore Libraries after a relink, `nm -Uj` → `nm -Ujp` | 1.717 → 0.763 s | | | | Full check on the same 335 MiB arm64 `Telegram.debug.dylib`, six warm runs each (1.702–1.775 and 0.754–0.774 s). Same Mac. A matching stamp skips this check. |
| 2026-12-26 | fe58075ac → e292c81da | Linux x64, helper fingerprint check after a ChatUI edit | 8.517 → 4.767 s | | | | [Three warm runs](https://github.com/vezmenov/telegram-macos/actions/runs/51996244378), 8.317–8.773 and 4.700–4.858 s. Swift 6.4.4, EPYC 9V74, 4 vCPUs, 15 GiB. Both versions read the same 22 packages and returned the same 16 fingerprints. Native file markers enabled all helper targets for this measurement of manifest and source reads alone. |
| 2026-12-26 | fe58075ac → e292c81da | Windows x64, same helper check after a ChatUI edit | 34.591 → 21.277 s | | | | [Three warm runs](https://github.com/vezmenov/telegram-macos/actions/runs/51996354035), 33.096–36.660 and 21.214–24.670 s. Swift 6.4.4, AMD family 25, 4 vCPUs, 16 GiB. Same fixture, 22 packages and 15 identical helper fingerprints. |
| 2026-12-26 | 99dc5cf674 | `LoomTelegram` Debug `loom-screens`, clean second checkout at the same real path, empty → seeded local compilation CAS | 117.788 → 14.929 s | | | | [Three alternating paired runs](https://github.com/TelegramMessenger/telegram-macos/issues/4163#issuecomment-8101469972), median wall time (file/module/link counts not measured), ranges 117.550–118.996 and 14.783–15.032 s; 0/114 → 114/114 cacheable tasks. Ubuntu 24.04 x86-64, Xeon 8573C (2 cores, 4 threads), 15 GiB, Swift 6.4.4, four build jobs, identical cache-enabled flags. Seed 123.779 s, 333 MiB, local copy ~0.164 s; no remote transfer measured. No-op 5.014 → 4.975 s; private edit 7.119 → 8.992 s (exploratory post-verification timings). One primary compilation key and materialized object SHA verified in each seeded clean run; all six clean executable hashes matched; edit/undo probes and three targeted tests per final arm passed, but edited/restored executable hashes differed between arms (cause unknown). No production flags or general cache correctness claim; full app, other machines/paths/OS and rollout untested. [Driver](https://github.com/Aerennel/telegram-macos/commit/80118353e0e08cea2147d99bc4bfff0193b128b2), [CI](https://github.com/Aerennel/telegram-macos/actions/runs/52004815493). |
| 2026-12-27 | 2cc568427 → 5e8cc0d6d | Ubuntu 24.04 x64, `build.py --unchecked --test` through the first Cargo error (empty native folder) | 0.6827 → 0.1200 s | 0 | 0 | 0 | [Six warm pairs](https://github.com/vezmenov/telegram-macos/actions/runs/52017069447/job/160832491254), ranges 0.6611–0.6866 and 0.1182–0.1246 s. Skipping unused record inputs saved 9033 directory scans and two compiler queries. Ordinary record hit 0.6142 → 0.6132 s. |
| 2026-12-27 | 2cc568427 → 5e8cc0d6d | Windows Server 2025 x64, `build.py --unchecked --test` through the first Cargo error (empty native folder) | 0.9036 → 0.1948 s | 0 | 0 | 0 | [Six warm pairs](https://github.com/vezmenov/telegram-macos/actions/runs/52017069447/job/160832490971), ranges 0.8973–1.0005 and 0.1934–0.1994 s. Skipping unused record inputs saved 8400 directory scans and two compiler queries. Ordinary record hit 0.8542 → 0.8613 s. |
| 2026-12-27 | 0de63653 → d3d00ccc | Windows 11 x64, package.py executable on Telegram Desktop (269 MB) | 104.69 → 0.33 ms | 0 | 0 | 0 | Same 38 imports. Peak traced Python allocations 538 MB → 16 kB. Median of nine warm pairs per row, packaging steps only. |
| 2026-12-27 | 0de63653 → d3d00ccc | Ubuntu 24.04 x64, check_versions and library_folders on libLLVM.so.20.1 (144 MB) | 112.87 → 0.44 ms | 0 | 0 | 0 | Same version diagnostics and search path. Peak traced Python allocations 144 MB → 14 kB. |
| 2026-12-27 | 998a2257 → 4d6cefc9 | Ubuntu 24.04 x64, package.py relocate, 128 MiB test program and one library | 181.56 → 0.28 ms | 0 | 0 | 0 | Nine warm pairs, 174.95–217.83 → 0.25–0.48 ms. Bytes written 134,248,816 → 44. Small control (31,064 bytes) 0.21 → 0.15 ms. Identical output, both packages launched after moving. |
| 2026-12-27 | dd25969f9 | macOS, full TelegramHost GPUI Debug, regenerate both missing `.tgskin` archives | 49.47 s (41.59–51.98) → 50.21 s (46.83–51.33) | | | | [Three warm series before, then three after](https://github.com/TelegramMessenger/telegram-macos/issues/4163#issuecomment-8114307077). Before each series, moved both archives from `skins/OfficialSkins` outside the checkout. All three rows show medians and ranges for the same command with `--jobs 6`. Apple M4, 10 cores, 24 GB, macOS 27.2.1, Loom 8b1e41424, normal macOS and Codex background activity. File, module and link counts were not measured. |
| 2026-12-27 | dd25969f9 | f, first unchanged run immediately after regenerating the archives | 43.60 s (41.52–54.62) → 2.04 s (1.58–2.23) | | | | Only this run got faster. Before the fix all three runs entered SwiftPM. After the fix all three reused the last build. Packing the archives no longer changes the input fingerprint through the modification time of `OfficialSkins`. |
| 2026-12-27 | dd25969f9 | f, second unchanged run in the same series | 1.39 s (1.29–2.01) → 1.59 s (1.36–2.12) | | | | Both versions reused the last build. |
| 2026-12-27 | 7b51fbe1 → 7b1475d0c6 | Ubuntu 24.04 x64, collect Linux licences for 40 libraries from FFmpeg | 2.306 s → 65 ms | 0 | 0 | 0 | Seven warm pairs, 2173–2355 → 52–82 ms. One dpkg search instead of 40, all 47 files identical. One library took 55 → 58 ms. |
| 2026-12-27 | f41eb37d → 18dd4166 | Ubuntu 24.04 x64, package.py --jobs 2, test app with two Release Swift helpers | 7.788 → 7.202 s | 0 | 0 | 0 | Seven warm pairs, 7.726–7.911 → 7.155–7.346 s. One helper pass instead of two. All 26 unpacked files matched and both helpers ran after moving. Ryzen 9 9950X VM, 3 vCPUs, 4.8 GiB, container limited to 1 CPU and 1450 MiB. Swift 6.4.4, Python 3.12.3, background services and a separate Rust build. |
| 2026-12-27 | db1bd9293 | macOS 27.2.1, M4, 10 cores, 24 GiB, TelegramHost `build.py --unchecked` Debug cache hit | 276.37 → 159.36 ms | 0 | 0 | 0 | 12 warm pairs in alternating order, 268.92–325.28 → 156.89–196.78 ms. Swift 6.4.4 and rustc 1.96.1 report their versions during the source scan. Timed `main()` on the checkout with Loom, an empty engine directory and a fixture output, with downloads in the background. |
| 2026-12-27 | db1bd9293 | Same check with `--configuration release` | 276.31 → 159.51 ms | 0 | 0 | 0 | 12 warm pairs, 268.60–306.02 → 154.33–180.83 ms. Both configurations reused the original records and rejected them after a change to `--sample-account`. |
| 2026-12-27 | 5b29a2d49 | macOS 27.2.1, M4, 10 cores, 24 GiB, warm `tools/engine/stage.py` | 4.523 → 2.097 s | 0 | 0 | 0 | Six alternating pairs in one folder, 4.441–4.649 → 2.033–2.176 s. Python 3.12.13, public Telegram-iOS c97d9c5c6, varying background load from another build and a toolchain download. Skipped 26,116 of 26,503 regex calls on Swift sources. All 6,722 files including the cache matched byte for byte. |
| 2026-12-27 | 053244491 | macOS 27.2.1, M4, 10 cores, 24 GiB, TelegramHost reuse after unchanged engine staging | 0/6 → 6/6 reused | 0 | 0 | 0 | Six alternating warm pairs in one folder, real build key and fixture output. All 6,722 files matched. Python 3.12.13, public Telegram-iOS c97d9c5c6, variable background load. Median `tools/engine/stage.py` time 1.922 → 1.954 s (1.910–1.957 → 1.929–2.087 s). No app build timed. |
| 2026-12-27 | 75e8b967b | macOS 27.2.1 arm64, Xcode 27.3, f, `noop --xcode-package NumberPluralization` | 1.7 → 1.0 s | 0 | 0 | 0 | Six alternating warm pairs on one DerivedData folder, 1.6–1.8 → 0.9–1.1 s. Each run had a fresh synthetic `CODEX_TOOL_CALL_ID`, `SWIFT_DETERMINISTIC_HASHING=1` and `-jobs 2`. Omitting the ID from the package build environment cut new Xcode build descriptions from six to zero. |
| 2026-12-28 | a2e5e4281 | macOS 27.2.1, M4, 10 cores, 24 GiB, warm `tools/engine/stage.py --jobs 2` | 1.999 → 1.871 s | 0 | 0 | 0 | Six alternating pairs in one folder, 1.972–2.030 → 1.822–1.900 s. Python 3.12.13, public Telegram-iOS 3c1574a8b, one-minute load 4.82–5.24. Skipped 4,826 calls to `bytes.replace` on inputs without a carriage return. All 6,724 files including the cache matched by path and SHA-256. |
| 2026-12-28 | e2d7965f0 | macOS 27.2.1, Xcode 27.3, M4, 10 cores, 24 GiB, repeated `scripts/xcode27.sh` | apply 1132 → 798 ms, revert 882 → 538 ms | 0 | 0 | 0 | Six alternating warm pairs on copies of all 19 inputs. Apply 1121–1157 → 789–814 ms, revert 868–913 → 532–545 ms. The TelegramHost cache check on this subset with a fixture output went from 0/6 to 6/6 hits in each direction and still missed on every real edit. Public Telegram-iOS c97d9c5c6, one-minute load 1.57–2.26. No app build. |
| 2026-12-28 | ef177f604 | macOS 27.2.1 arm64, M4, 10 cores, 24 GiB, TelegramHost window `cargo metadata` | 308.88 → 286.20 ms | 0 | 0 | 0 | Eight alternating warm pairs offline with Cargo 1.100.0 and a full cache, 302.20–327.30 → 281.36–299.39 ms, one-minute load 2.26–2.32. Starting from Loom’s lock each time gave identical output locks. With only 381 native crate archives cached, metadata went from 0/4 to 4/4 successful runs, avoiding 287 extra archives (80,922,784 compressed bytes). |
| 2026-12-28 | 92c32ab9a | Windows 11 x64, Ryzen 9 7945HX, 16 cores, 15.7 GB, f, `build.py` in the run after a build of the full Debug app | 212 → 6.6 s | 0 | 0 | 0 | Three warm runs each, 206–219 → 5.9–6.9 s, Swift 6.4.4. The speech library is no longer built in every run (Linux too), and the dates of folders come from the folders themselves on Windows, so the run sees that nothing changed. |
| 2026-12-28 | a2e5e4281 | macOS 27.2.1, Xcode 27.3, M4, 10 cores, 24 GiB, `scripts/xcode27.sh revert` | restore 944 → 857 ms, repeat 662 → 569 ms | 0 | 0 | 0 | Six alternating warm pairs on copies of all 19 inputs with local edits and separate Sparkle and Telegram-iOS checkouts. Restore 939–972 → 842–884 ms, repeat 640–704 → 554–586 ms. Splitting paths in Bash removed 36 and 32 external commands respectively. One-minute load 5.31–6.70. No app build. |
| 2026-12-28 | 6d11643af | macOS 27.2.1, M4, 10 cores, 24 GiB, warm `tools/engine/stage.py --jobs 2` after a `PeerId.fbs` edit | 175.20 → 2.24 s | 0 | 0 | 0 | Three matching schema edits in one folder, 170.16–198.85 → 2.21–2.33 s. Reused the Lean outputs after checking their contents. Python 3.12.13, public Telegram-iOS 3c1574a8b6, flatc 24.12.23, Lean 4.36.0, variable background load. Of 6,724 files only the cache stamp differed. No app build timed. |

## 5. Next ideas

- On Linux a repeated `swift build` plans and emits the changed modules strictly one after another, whatever they depend on: after a change in `LoomCore` 143 modules took 107 s that way, though the longest chain of dependencies is 34 s. `--jobs 8` and `--jobs 16` don't change it, and a package of eight modules that don't know each other shows the same, so the cause is in the build system. Deleting `XCBuildData/build.db` makes it parallel, but then all C code compiles again (470 and 475 s instead of 335 s). Until it's fixed there, each second that a module needs to be emitted counts in full. `swift build --experimental-trace-events-file <file>` shows the steps with their times.
- Measure b for `LoomNative`, `SharedCore` and `TelegramContext` (the LoomNative and SharedCore probes need a declaration that doesn't change legacy UI).
- Scenario b is where builds are slow. Rank hub code by how often it changes and move what only one feature uses out of the hub.
- Why scenario b recompiles nearly every file is answered (section 2, hand-written `==`). Modules on the rebuild paths that still declare `==`: `TelegramUtils` (7 or more), `TelegramTheme` (4), `TelegramContext` (2), `LoomNative` (4, frozen), `ChatModeTypes` (7), `ChatHistoryModel` (15), `PremiumUI` (1), `StarsUI` (4), `ChatUI` (30). Each one that stops declaring it makes its own interface changes recompile only the files that use its names. Where the custom equality differs from the synthesized one, move the type to a small stable module as with `SelectorValues`. `TelegramUtils` dropped its operators through `ValueEquatable`/`ValueComparable` but gained little (2,490 to 2,428 files): the driver also treats its extension members on TelegramCore types (`Peer.displayTitle`, `Message` helpers, error descriptions) as changed on every interface change, and nearly every ChatUI file looks up members of `Peer` or `Message`. The same holds for any module that extends widely used types; moving such extensions into a module that rarely changes is the next lever.
- A hub change also rebuilds about ten levels of modules one after another (TelegramUtils, ChatModeTypes, PremiumUI, StarsUI, ChatUI, StoriesUI, ChatListUI, ShareUI, PeerInfoUI, the app), mostly screen-to-screen edges that are already recorded debt; breaking them shortens the wall time of every hub change. Timeline of a `PremiumUI` change (98 s): PremiumUI 41 s, StarsUI 44 s, ChatUI 49 s, then ChatUI compiles about 470 files while its eight screen dependents wait, StoriesUI and ChatListUI 75 s, ShareUI and PeerInfoUI 80 s, the app 92 s. The largest cuts are `StoriesUI -> ChatUI` and `ChatListUI -> StoriesUI` (agy's packages). Cutting only `PeerInfoUI -> ShareUI/ChatListUI` (7 and 2 files, mostly `*LoomLibrary.swift`, using `SavedPeersController`, `SavedPeersMediaSearch` and `ForumUI`) saves an estimated 5-10 s because `ShareUI` still waits for `ChatListUI`.
- Noise: repeated runs of the same build differ by up to about 5 s. Read wall-time gains together with the file counts: where files dropped 30-80% (ImageDecodeXPC, ShortPeerRow, PremiumUI, InputView, ChatModeTypes, InlineStickerLayer, ColorPalette, AlertsUI, LoomAppKit, TelegramContext, InputDataUI) the gain is real; where files moved 0-3% (LoomNative, Localization, InAppSettings, TelegramUtils) most of the 5-7% wall gain may be noise, and the conversion mainly keeps those modules from re-growing the cascade. FoundationUtils' one internal `<` was tried and reverted (2,926 to 2,918 files).
- Modules that still declare operators: `LoomNative` (6, legacy UI, 118 commits in 30 days, about 132 dependents: the largest remaining cascade, needs the owner's call), `ChatUI` (35, but converting them all moved a `ChatUI` interface change only from 504 to 501 files: its dependents name its types, so operators are not its cascade; not worth the diff), agy's `StarsUI` (4, 228 commits in 30 days), `ChatHistoryModel` (16, 77 commits), `ChatListUI`, `StoriesUI`, `SceneEffects`, and small low-churn modules (`SwiftMath`, `PhoneNumberUtils`, `LoomStore`). `IdentifiedEquatable`, `ColorEquality`, `SelectorValues` and `Colors` keep theirs on purpose: they change about once a month.
- Any operator a module declares cascades, not only `==` and `<`: a `+`, `-`, `*` or `/` reaches even more files. The traces for a `PeerInfoUI` interface change (89 of the app's roughly 100 Swift files recompile, only 8 of which import `PeerInfoUI`) put 41 of those files behind `+`, `-` and `*` from `ProfileOrbitPoint`, declared in `ProfileOrbit.swift`, which is a symlink into the telegram-ios submodule (shared code, not ours to edit). The other reasons were `PeerInfoUI`'s extensions on outside types (`PeerMediaCollectionMode` 12 files, `PeerStoryStats` 11, `NSBundle` through the generated `Bundle.module` 3, `AppAction` 3) and its generated `L` strings accessor (5). Every app file records an external dependency on every module the app loads, so trimming imports does not help; names do.
- `LoomNative`'s 41 CGPoint, CGSize, CGVector and Dictionary arithmetic operators moved unchanged into a separate re-exported module made no difference (3,185 files before and after for a `LoomNative` interface change; tried and reverted 2026-12-04). LoomNative's cascade is its widely used type names (`View`, `Control`, `ImageView` ...) and its extensions on AppKit types, not operators.
- Extension members and top-level type names are the remaining cascade source, and they are harder to cut than operators. The driver's remarks show missing fingerprints for top-level type names too (`View`, `Control`, `PremiumBoardingController`), so every file that mentions any type of a changed module recompiles; operators were special because `==` is used everywhere without naming a module. Moving extension members out only helps files that use a busy module's extensions without naming any of its types. For LoomNative that would mean splitting the 3,485-line `AppKitExtensions.swift`, which references 18 LoomNative types (`View`, `ImageView`, `System`, `DrawingContext`, `TextViewBlockQuoteData` ...) and changes 9 times a month itself; not worth it. The larger structural lever stays the rebuild chain (section 5 above): screen-to-screen edges like `StoriesUI -> ChatUI` and `ChatListUI -> StoriesUI` serialize ten levels of module builds after every hub change.
- A package's own test graph can differ from the app's. When a SharedCore member is also declared directly by a dynamic product, Xcode builds that member as a separate `_PackageProduct` framework in package test workspaces, and test targets that reach it only through `SharedCore` fail to link (this happened when `ImageDecodeXPC` declared `IdentifiedEquatable`). Declaring the member in the test target is not allowed (lint-deps: SharedCore member declared directly); keep members out of dynamic products instead. A private type whose `==` compares every stored property in order can take the synthesized `==`, which also declares no operator. Link-test the packages that depend on a dynamic product after changing its dependencies.
- The December 3 declaration audit counted 40 changes in 30 days for `InputDataUI`'s `LoomScreenController.swift` and 21 for `LoomModalController.swift`. It counted 20 for `FeatureNavigationHooks.swift`, which now lives in `FeatureNavigation`. That package still uses `LoomModalController` to propagate the checkout analytics context to the active page.
- Fewer packages, targets and edges shrink the ~37 s planning floor. Removing a direct edge only speeds up b when the package then leaves the hub's transitive dependent set.
- The `rnoise` C library is declared by about 40 packages that never import it, but not by accident: 90f68acc1a added it so the xcodebuild test bundles (`Tests/run-tests.sh`) link. Removing those edges means proving each package's test bundle still links; the planning gain is too small to measure.
