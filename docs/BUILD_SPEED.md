# Debug build speed

This doc coordinates the work on incremental Debug build speed: how we measure it, which changes have helped and who is working on which packages. The goal is a fast edit-build-run loop. App behaviour must not change at all, so every change here is a pure move, a narrower access level or a dependency replaced by a hook.

Read first: [AGENTS.md](../AGENTS.md), [START_HERE](START_HERE.md), [ARCHITECTURE](ARCHITECTURE.md) and [HOW_TO: Add, remove or break a dependency](HOW_TO.md#add-remove-or-break-a-dependency). `python3 -B tools/lint-deps` checks the package graph, and `python3 -B tools/tgcheck --changed` typechecks the targets you touched in seconds.


## 1. How to measure

Measure on the same machine, with the same Debug build command and the same DerivedData folder every time, starting from a warm build (run the command once and let it finish before the first measurement):

```
../loom-ui-refactoring/tools/buildlock.sh xcodebuild -workspace Telegram-Mac.xcworkspace -scheme Telegram \
  -configuration Debug -destination 'platform=macOS,arch=arm64' -derivedDataPath <DD> \
  -skipPackagePluginValidation MACOSX_DEPLOYMENT_TARGET=12.0 -showBuildTimingSummary build
```

`python3 -I tools/build-speed/measure.py <scenario> [<module>] --dd <DD> --out <folder>` does one measurement: it makes the scenario's edit, builds, undoes the edit and builds again (a second sample that leaves the tree warm), and appends both results to `<folder>/results.jsonl`. It reads every number from the build log:

| Number | Where it comes from |
|---|---|
| Wall time | The xcodebuild run, from start to `** BUILD SUCCEEDED **`. |
| Swift files compiled | Distinct files in `SwiftCompile normal arm64 /path/File.swift (in target ...)` lines, also per target. Don't count `.o` files by modification time: the compiler leaves an unchanged object file alone, so a build that recompiled 2,485 files rewrote only a handful. |
| Modules rebuilt | Targets with a `SwiftEmitModule` step. |
| Targets relinked | `Ld` steps: the packages' prelinked `<Name>.o`, the `SharedCore` framework, the app and its services. |
| Where the time goes | The `-showBuildTimingSummary` table at the end of the log (`SwiftCompile`, `SwiftDriver`, `SwiftEmitModule`, `Ld`, `PhaseScriptExecution`, ...). |

Run a no-op build until it compiles nothing before the first measurement. After a change to compiler flags, the SDK or the project files, Xcode rebuilds the precompiled Clang modules and the C files that use them over several builds (157, 56, 32, 6, then 0 modules in one run); measurements taken during that ripple are wrong.

The scenarios:

| | Edit | What it shows |
|---|---|---|
| a | The body of a `private` function in a hub (`TGUIKit`, `TelegramTheme`, `TelegramUtils`, `InputDataUI`, `SharedCore`) | Whether a change that can't affect other modules still rebuilds them |
| b | A new `public` declaration in the same hub file | The cost of a hub's interface change: every module that imports it, directly or through `SharedCore` |
| c | A private function body in a big feature package (`ChatUI`, `ChatListUI`, `SettingsUI`, `StarsUI`) | The normal feature-work loop |
| d | One `.loom` screen (whitespace in a document) | The screen build plugin and what it reruns. A running Debug app reloads `.loom` changes live without any build |
| e | `Telegram-Mac/en.lproj/Localizable.strings` (one new key, written as UTF-16) | The strings and resource phases. The running Debug app reloads English strings live |
| f | Nothing (no-op rebuild) | The fixed cost of every build: planning, scripts that always run, signing, relinks |

Write every result in section 4 with the date, the commit, the scenario and all four numbers.

About 37 s of every command-line build is planning before any task runs: resolving the package graph (18 s), the package and target dependency graphs (11 s), plugins, the project description and provisioning (6 s). It grows with the number of packages, targets and edges. `-disableAutomaticPackageResolution` saves about 7 s of it per xcodebuild run (no-op 40 s to 34 s; every package is local, and a newly added local dependency is still picked up). The documented app build and the package test runner (`scripts/xcodebuild-test-with-metallibs.sh`, two xcodebuild runs) pass it; keep the measurement command in this section unchanged so numbers stay comparable. Xcode keeps the package graph loaded between builds, so the IDE pays much less of it.


## 2. Patterns that work here

Each change removes one cause. Measure before and after, and say in the commit which scenario got faster or which edges went away.

- **A `<Name>Hooks` struct instead of a package dependency.** A package that needs one call into another feature declares a struct of closures (`public struct <Name>Hooks { public var openX: (...) -> Void }` with a static `current`), and `Telegram-Mac/packages-integration/hooks/` installs it at launch. The dependency edge goes away, and with it every rebuild of this package when the other one changes ([HOW_TO](HOW_TO.md#reach-app-only-code-from-a-package-hooks-and-app-actions)).
- **`LoomScreens.open` or `FeatureNavigationHooks` instead of importing another screen package.** A screen package opens another feature's screen by id (`LoomScreens.open("<id>", context:, presentation:)`, `navigate.*` or `ui.open` in a document), or through a closure on `FeatureNavigationHooks` in `InputDataUI` when several packages need the same call.
- **Moving feature code out of hubs.** Code in `TelegramUtils`, `TelegramTheme`, `InputDataUI`, `TelegramContext` or `SharedCore` that only one feature uses moves into that feature (or into a small library package when several share it; screen packages can't depend on each other). Any non-private declaration change in a hub rebuilds every module that depends on it, in full: 88 modules and 2,485 files for `TelegramUtils`. The same change in a feature package rebuilds one module. Check the hub's own files and its `*Share` twin target before moving a file.
- **Narrowing `public` to `internal` doesn't help Debug builds.** Debug compiles packages with `-enable-testing`, so internal declarations are part of the module interface too: adding an `internal let` to `TelegramUtils` rebuilt the same 88 modules and 2,485 files as a `public let` (198 s against 171 s). It still shrinks the API that other modules can depend on, but don't expect faster builds from it.
- **No hand-written `==` in a module that changes often.** The Swift driver treats every top-level name of a changed module as changed (their fingerprints are missing) and tracks top-level names without the module that declares them. Operators are top-level names, so a module that hand-writes any `==`, even as a `static func ==` inside a type and even on a `private` type, makes each of its interface changes recompile every file in every dependent target that uses `==`, whether or not it imports the module. Synthesized `Equatable` doesn't do this. Prefer synthesized conformances; for equality by id, conform to `IdentifiedEquatable` (a protocol default in its own small module supplies the `==`, as in `AlertsUI`); for any other custom equality, conform to `ValueEquatable` and move the body of `==` unchanged into `isValueEqual(to:)` (as in `ShortPeerRow`), which works for retroactive conformances too; when equality must be custom in another way, keep the type in a small module that rarely changes (`ValuesSelectorValue` moved from `InputDataUI` into `SelectorValues`: an `InputDataUI` interface change went from 2,177 to 1,482 files). See the incremental remarks with `.unsafeFlags(["-driver-show-incremental"])` on one target, in the build's xcactivitylog.
- **Splitting hotspot files by pure moves.** A big file that many edits touch recompiles whole for each one. Splitting it into files by type or extension (moves only, no logic changes) makes each edit recompile less.
- **Removing unused imports and dependencies.** `python3 -B tools/lint-deps --fix-unused` drops declared but unused dependencies, and then `--update-baseline` shrinks the recorded debt. Remove `import X` lines a file doesn't need: each one is an edge the build system has to respect.
- **Explicit types on slow expressions.** Find them with `-Xfrontend -warn-long-expression-type-checking=200` and `-warn-long-function-bodies=200` (in `OTHER_SWIFT_FLAGS` for a local run only), then give the slow literal or closure an explicit type. CI's Swift 6.2 times out on big mixed literals that local Swift handles; build them as a typed `let fields: [String: Value] = [...]` first.

What doesn't belong here: behaviour changes, edits to `packages/Loom` (the engine, its own repository), `submodules/` or `tools/agent-harness` (Dictator), improvements to TGUIKit or other legacy UI (deletions and the smallest Loom hooks only), feature dependencies in hubs, and new `--accept-new` lint-deps debt.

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
| 2026-12-03 | ec736bc9f1 | a: private body in `TGUIKit` | 45 s | 1 | 1 | 7 | |
| 2026-12-03 | ec736bc9f1 | a: body of a public function in `SharedCore` | 47 s | 1 | 1 | 7 | |
| 2026-12-03 | ec736bc9f1 | c: private body in `ChatListUI` | 46 s | 1 | 1 | 4 | |
| 2026-12-03 | ec736bc9f1 | c: private body in `SettingsUI` | 47 s | 1 | 1 | 4 | |
| 2026-12-03 | ec736bc9f1 | c: private body in `StarsUI` | 46 s | 1 | 1 | 4 | |
| 2026-12-03 | ec736bc9f1 | b: new `public let` in `TelegramTheme` | 186 s | 2,569 | 103 | 7 | the most expensive hub: ChatUI 513 files, WalletUI 106, the app 106 |
| 2026-12-04 | de78a48ebd | b: new `public let` in `LoomAppKit` | 190 s | 1,948 | 127 | 7 | was 227 s and 2,937 files; seven operators through `ValueEquatable`/`ValueComparable` |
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


## 5. Next ideas

- Measure b for `TGUIKit`, `SharedCore` and `TelegramContext` (the TGUIKit and SharedCore probes need a declaration that doesn't change legacy UI).
- Scenario b is where builds are slow. Rank hub code by how often it changes and move what only one feature uses out of the hub.
- Why scenario b recompiles nearly every file is answered (section 2, hand-written `==`). Modules on the rebuild paths that still declare `==`: `TelegramUtils` (7 or more), `TelegramTheme` (4), `TelegramContext` (2), `TGUIKit` (4, frozen), `ChatModeTypes` (7), `ChatHistoryModel` (15), `PremiumUI` (1), `StarsUI` (4), `ChatUI` (30). Each one that stops declaring it makes its own interface changes recompile only the files that use its names. Where the custom equality differs from the synthesized one, move the type to a small stable module as with `SelectorValues`. `TelegramUtils` dropped its operators through `ValueEquatable`/`ValueComparable` but gained little (2,490 to 2,428 files): the driver also treats its extension members on TelegramCore types (`Peer.displayTitle`, `Message` helpers, error descriptions) as changed on every interface change, and nearly every ChatUI file looks up members of `Peer` or `Message`. The same holds for any module that extends widely used types; moving such extensions into a module that rarely changes is the next lever.
- A hub change also rebuilds about ten levels of modules one after another (TelegramUtils, ChatModeTypes, PremiumUI, StarsUI, ChatUI, StoriesUI, ChatListUI, ShareUI, PeerInfoUI, the app), mostly screen-to-screen edges that are already recorded debt; breaking them shortens the wall time of every hub change. Timeline of a `PremiumUI` change (98 s): PremiumUI 41 s, StarsUI 44 s, ChatUI 49 s, then ChatUI compiles about 470 files while its eight screen dependents wait, StoriesUI and ChatListUI 75 s, ShareUI and PeerInfoUI 80 s, the app 92 s. The largest cuts are `StoriesUI -> ChatUI` and `ChatListUI -> StoriesUI` (agy's packages). Cutting only `PeerInfoUI -> ShareUI/ChatListUI` (7 and 2 files, mostly `*LoomLibrary.swift`, using `SavedPeersController`, `SavedPeersMediaSearch` and `ForumUI`) saves an estimated 5-10 s because `ShareUI` still waits for `ChatListUI`.
- Noise: repeated runs of the same build differ by up to about 5 s. Read wall-time gains together with the file counts: where files dropped 30-80% (ImageDecodeXPC, ShortPeerRow, PremiumUI, InputView, ChatModeTypes, InlineStickerLayer, ColorPalette, AlertsUI, LoomAppKit, TelegramContext, InputDataUI) the gain is real; where files moved 0-3% (LoomNative, Localization, InAppSettings, TelegramUtils) most of the 5-7% wall gain may be noise, and the conversion mainly keeps those modules from re-growing the cascade. FoundationUtils' one internal `<` was tried and reverted (2,926 to 2,918 files).
- Modules that still declare operators: `TGUIKit` (6, frozen legacy UI), `TelegramMediaUtils` (4; `MediaSenderContainer` and its subclass `ArchiverSenderContainer` each declare an `==` overload chosen by static type, so a protocol method would change which one runs), `AvatarUI` (3), `InputTextView` (1), `HTMLBubbles` (1), `PeerInfoUI` (9) and the claimed `StarsUI`, `ChatListUI`, `ChatHistoryModel`, `StoriesUI`, `ChatUI` (few dependents).
- The next lever is the other cascade source: extension members a module adds to widely used types (`Peer`, `Message`, `NSView`, `NSColor`, `CGRect`) and its widely used top-level names. Moving such extensions from modules that change often into small modules that rarely change would shrink the rebuild of TelegramUtils, LoomNative, Localization and InAppSettings changes the way the operator work did for the others.
- The hub declarations that change most (commits in 30 days that touched a non-private declaration): `InputDataUI` `LoomScreenController.swift` 40, `LoomModalController.swift` 21, `FeatureNavigationHooks.swift` 20; `TelegramTheme` `TelegramThemeHooks.swift` 12 (mostly `TelegramThemeImage` cases), `Appearance.swift` 10. Each one costs a scenario b build for everyone. `FeatureNavigationHooks` (app action keys, their input types and the analytics wrappers) is the best candidate to move out of `InputDataUI`, but its types are used across many screen packages, so it needs a plan with the other claim holders.
- `FeatureNavigationHooks.swift` (20 declaration changes in 30 days) could move out of `InputDataUI` into a `FeatureNavigation` package that depends on `InputDataUI` (it uses `LoomModalController`), `TelegramContext`, `TelegramTheme` and `AppAnalytics`; nothing else in `InputDataUI` uses its symbols. Measured projection: 87 files in 29 packages, the app and 3 tool packages use it, and with their own dependents and the app a change there would still rebuild 33 packages and 1,542 of the 2,177 files a public `InputDataUI` change recompiles today (-29%). ChatUI (477 files), WalletUI and the app stay in the set, so wall time would drop only from about 170 s to an estimated 130-145 s, for edits to about 85 files, about 30 lint-deps allow entries and the app's project file. Not done (2026-12-03): the gain doesn't justify the churn on packages other agents hold.
- Fewer packages, targets and edges shrink the ~37 s planning floor. Removing a direct edge only speeds up b when the package then leaves the hub's transitive dependent set.
- The `rnoise` C library is declared by about 40 packages that never import it, but not by accident: 90f68acc1a added it so the xcodebuild test bundles (`Tests/run-tests.sh`) link. Removing those edges means proving each package's test bundle still links; the planning gain is too small to measure.
