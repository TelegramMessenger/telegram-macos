# How to

Task recipes for coding agents. Each one lists the steps, the files to touch, the docs that hold the details and how to prove the change. `tools/tgdocs/tgdocs how "<task>"` prints the recipe that matches a task; `tools/tgdocs/tgdocs how` lists them all. The rules in [AGENTS.md](../AGENTS.md) apply to every recipe. Run commands from the root after the [quickstart](START_HERE.md#agent-quickstart). Replace angle-bracket placeholders with your own values.

## Add a screen, modal or panel

1. Read [START_HERE §5](START_HERE.md#5-creating-a-new-screen), the [design guidelines](loom/design/guidelines.md) and [snippets](loom/design/snippets.md). Find the feature with `tools/tgdocs/tgdocs modules settings` and `tools/tgdocs/tgdocs module SettingsUI`, replacing the example names.
2. From the root run `export PATH="$PWD/tools/loom:$PATH"`. Then run `loom new screen demo.send` in `packages/<Pkg>/Sources/<Pkg>/Loom/` with an unused ID. Replace the sample body, `.mock.json` data and `.test.loom` assertion. Return to the root.
3. Compose skin contracts and prelude components. Keep state, formatting, bindings and actions in Loom. Use `meta presentation = "modal"` for a modal. Follow [Add or change a string](#add-or-change-a-string) for visible text.
4. Reuse `app.*` and [shared data](loom/screens/app-data.md). For missing reads or effects use [generated bindings](#add-a-loom-library-function) from `packages/LoomTelegram/Sources/LoomTelegram/Resources/TelegramLibraries.json`. Existing screen libraries may only shrink.
5. Register the ID with `LoomScreenRegistry` and open it with `LoomScreens.open`, `ui.open` or an existing `navigate.*` action. See the [frozen account example](START_HERE.md#worked-example-the-frozen-account-notice-settingsui).
6. [Review live](#fix-a-ui-bug-in-a-loom-screen) with `tools/tgdev/tgdev shot --window <id> -o <file>.png` in day and night. For skin edits keep `python3 -B skins/pack.py skins/<skin> --watch` running. Test changed Swift bindings per [§7](START_HERE.md#7-testing) and run the [pre-commit checks](#check-a-change-before-committing).

## Add a setting or a toggle to a Settings page

1. Run `tools/tgdocs/tgdocs where "Check Spelling While Typing"` with a nearby title. In [settings.general.loom](../packages/SettingsUI/Sources/SettingsUI/Loom/settings.general.loom), trace `spellWhileTyping` from `settings.get("input.spell_check")` through `settingKeys`, `switches()` and the `SettingsPage` row to `on toggle(id)`.
2. Check the [settings allow-list](loom/screens/app-data.md#settings-allow-list). For a new local key follow the matching storage helper in `LoomAppSettingsCatalog.make` in [LoomAppDataAppBackend.swift](../packages/TelegramCoreBackend/Sources/TelegramCoreBackend/LoomAppDataAppBackend.swift). Update the table and `documentedKeys` in [the backend tests](../packages/TelegramCoreBackend/Tests/TelegramCoreBackendTests/LoomAppDataAppBackendTests.swift). Use TelegramEngine for server settings.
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
2. Run `tools/loom-telegram-gen/run`. It needs TelegramCore sources: initialise `submodules/telegram-ios` or set `TELEGRAM_ENGINE_SOURCES`. It rewrites `packages/LoomTelegramAPI/Sources/LoomTelegramAPI/TelegramReadSource.generated.swift`, the generated read backend and models in `packages/LoomTelegramEngineReads`, the generated write dispatch in `Telegram-Mac/packages-integration/hooks`, the demo manifest and [engine/telegram-api.md](loom/engine/telegram-api.md). Never edit the generated files by hand.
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

## Fix a UI bug in a Loom screen

1. Read [START_HERE §4](START_HERE.md#4-fixing-a-ui-bug) and the [design guidelines](loom/design/guidelines.md). Use the same `TG_ISOLATED_PROFILE` for Debug and [Dev Inspector](loom/tools/dev-inspector.md). Run `tools/tgdev/tgdev screens` and `tools/tgdev/tgdev windows`.
2. Edit the checkout document live using skin contracts. For skin edits select the skin and run `python3 -B skins/pack.py skins/<skin> --watch` while editing. Keep visual modifiers inside shared components.
3. Capture before and after with `tools/tgdev/tgdev shot --window <id> -o <file>.png`. Review both themes. Markup alone needs no rebuild, relaunch, tests or `loom check`. See [§5](START_HERE.md#verify-before-committing) for Swift or contract changes and [pre-commit checks](#check-a-change-before-committing).

## Fix a crash from a crash report

1. Use an anonymized local report and [matching symbols](CRASH_REPORTS.md).
2. Read the crashed thread top down to the first frame in Telegram code. `tgdocs where <TypeOrFunction>` finds its file; `tgdocs where <path>:<line>` prints the lines around it and the owning module.
3. Confirm the report and code come from the same build.
4. Typical causes: a background queue releasing UI objects, `inout` exclusivity traps after a move into a package, force unwraps of optional data, an API newer than macOS 10.13 without `#available`. See [START_HERE §9](START_HERE.md#9-common-bugs-and-how-to-avoid-them).
5. Write a test that crashes before the fix (`tgdocs module <Name>` shows the test target and the command to run one class).

## Fix a crash or bug in Swift code

Find the symbol with `tools/tgdocs/tgdocs where LoomScreenRegistry`, substituting the frame or type. Check callers, Loom documents, tests and string-based lookups before deleting code. Cover legacy fixes with a test or measurement. For engine fixes add a `LoomTests` or `LoomUITests` case. See [§7](START_HERE.md#7-testing).

## Parse untrusted bytes or add an XPC service

1. Bytes from the network, chats, files, widgets or plugins are parsed only in a sandboxed XPC helper. Extend the matching service first: `tgdocs modules xpc` and `tgdocs module ImageDecodeService` list them with their client packages.
2. A new service copies a small one (`CodeHighlightService`): `Telegram-Mac/<Name>Service/` with `main.swift`, `Info.plist` and `<Name>Service.entitlements`, a server module, a `packages/<Name>XPC` client, an XPC target in `Telegram.xcodeproj` embedded in "Embed XPC Services".
3. Cap input and output sizes, add a watchdog, validate every result in the app, and show a placeholder when the helper fails. Never fall back to parsing in-process.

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

## Reach app-only code from a package (hooks and app actions)

- **Hooks:** declare `public struct <Name>Hooks` with closures in the package and a static `install`/`shared`; install it from `Telegram-Mac/packages-integration/hooks/<Name>HooksInstall.swift`, called at launch. `tgdocs where <Name>Hooks` shows the struct and its installer.
- **App actions:** for one call, declare a key in the package (`static var featureVerb: Self { .init("feature.verb") }` in an `AppAction` extension) and register the handler in `Telegram-Mac/packages-integration/hooks/AppActionsInstall.swift` with `AppActions.register(.featureVerb)`. Call sites use `AppActions.perform(.featureVerb, context)` with a fallback.
- Never import another screen package, `AccountContext` or app singletons from a package.

Read: [screens/registry.md](loom/screens/registry.md) "App actions", [AGENTS.md](../AGENTS.md) "Adding a feature".

## Open another feature's screen

Use an existing `navigate.*` action or `ui.open("settings.aitools", [:], "modal")` with the registered ID from Loom. In Swift call `LoomScreens.open` as in [START_HERE §5](START_HERE.md#5-creating-a-new-screen). Keep feature packages independent. See the [registry](loom/screens/registry.md) for arguments and results.

## Run a package's tests

Use `tools/tgdocs/tgdocs module ChatUI` with the package name to find test classes. Apply [START_HERE §7](START_HERE.md#7-testing) to choose the suite.

- Use `tools/tgtest FrozenAccountFlowTests` with the relevant Swift package test class. To run the whole package use `tools/tgtest --package packages/<Name>`.
- For Xcode suites prepare the [native build inputs](../INSTALL.md) at the current pins. Run one suite at a time using the package test script, as in [ChatUI](START_HERE.md#proving-a-history-fix).
- For the portable parser suites on Linux run `tools/test-linux-parsers`. On Windows run `python tools/test-linux-parsers`. To cover another suite add one entry to its `SUITES` list. Suites run optimized and one test at a time, because the parsers have time limits. A suite that is slow to build and has no time limits can set `"optimized": False`.
- For markup alone check live day and night shots and skip test runs.

## Check ChatHistoryPosition and Loom on Linux

For [#729](https://github.com/TelegramMessenger/telegram-macos/issues/729), start at the root of a fresh `loom` checkout with Git and a Linux Swift toolchain. Skip the app quickstart, signing and framework setup. Initialize only the Loom revision pinned by the checkout.

```bash
(
    set -e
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

## Check a change before committing

1. Review [AGENTS.md](../AGENTS.md) and [START_HERE §7](START_HERE.md#7-testing). For Swift run `tools/tgcheck --changed` against an existing Debug build. Add `--base origin/loom` to include committed changes or `--flavour release` for beta, stable and App Store conditions. Check new API uses with `tools/tgcheck --1013 <package>`.
2. For UI run `python3 -B tools/lint-skin-coverage --ci` and `python3 -B tools/lint-skin-branches --ci`. Fix new raw uses even on warnings. Run `python3 -B skins/pack.py skins/<skin> --check` for each changed skin and `tools/skins/verify` for shared contract or skin changes. Check both themes before updating references.
3. For Swift run `python3 -B tools/lint-swift-size --ci`, `python3 -B tools/lint-platform --ci` and `tools/lint-native-ui --ci --base origin/loom`. Check [screen libraries](#shrink-a-screen-library) with `python3 -B tools/lint-libraries --ci`.
4. Run `tools/tgprecommit` for staged files or, with nothing staged, uncommitted changes. Use `tools/tgprecommit --base origin/loom` for the branch. Review failures and skips. Add `--run-tests` to run supported tests. Run listed Xcode suites separately.

## Migrate a platform service call

Use the existing input monitor as the worked example. A feature keeps the `PlatformObservation` from `Platform.current.input.monitorLocal` and cancels it when tracking ends. The protocol lives in PlatformServices; PlatformMac owns the native token. Read [platform services](ARCHITECTURE.md#platform-services) for the layer rules.

1. Locate the protocol. From the root run `python3 -B tools/tgdocs/tgdocs where PlatformInput`. The declaration is `PlatformInput` in [PlatformApplication.swift](../packages/PlatformServices/Sources/PlatformServices/PlatformApplication.swift). `monitorLocal` returns `PlatformObservation?`. `Platform.current` and `PlatformObservation.cancel()` are in [Platform.swift](../packages/PlatformServices/Sources/PlatformServices/Platform.swift). The headless stand-in in [HeadlessPlatform.swift](../packages/PlatformServices/Sources/PlatformServices/HeadlessPlatform.swift) returns `nil` from `monitorLocal`.
2. Follow a feature call, then the Mac implementation. [AltTabSwitcherController.swift](../packages/ChatListUI/Sources/ChatListUI/QuickSwitcher/AltTabSwitcherController.swift) stores the observation, starts the local flags monitor and cancels it in `stopInput()`. `python3 -B tools/tgdocs/tgdocs where monitorLocal` lists the protocol method, the headless stub and both Mac overloads. Open [MacInput.swift](../packages/PlatformMac/Sources/PlatformMac/MacInput.swift): `MacApplication` installs `NSEvent.addLocalMonitorForEvents`, wraps the token in `EventMonitor`, and `EventMonitor.cancel()` calls `NSEvent.removeMonitor` once. `MacApplication` itself is declared in [MacApplication.swift](../packages/PlatformMac/Sources/PlatformMac/MacApplication.swift) and installed as `input` from [MacPlatform.swift](../packages/PlatformMac/Sources/PlatformMac/MacPlatform.swift).
3. Test token cancellation. `python3 -B tools/tgdocs/tgdocs where testObservationCancelsOnce` finds the headless case in [PlatformRegistryTests.swift](../packages/PlatformServices/Tests/PlatformServicesTests/PlatformRegistryTests.swift): two `cancel()` calls run the handler once. `python3 -B tools/tgdocs/tgdocs module PlatformServices` prints `swift test --package-path packages/PlatformServices --filter PlatformRegistryTests`. On a Mac, run that command and confirm `EventMonitor` uses the same once-only cancel path.
4. Compare scoped counts. Run `python3 -B tools/lint-platform --json` and read `services.input` (`uses` against `ceiling`). `python3 -B tools/lint-platform --all --service input` lists remaining input sites. Then run the full scan `python3 -B tools/lint-platform --ci`. A finished migration keeps feature sources on `Platform.current.input` and leaves native monitor APIs in PlatformMac, so the scoped input count stays at the ceiling and the full scan stays clean.
5. Check the guides with `python3 -B tools/check-markdown-links.py docs/ARCHITECTURE.md docs/HOW_TO.md`.

**Worked example.** These commands were run from the repository root. The input monitor path is already on `Platform.current`, so the scans are clean.

Locate the protocol:

```sh
python3 -B tools/tgdocs/tgdocs where PlatformInput
```

```
## Declarations of PlatformInput
packages/PlatformMac/Sources/PlatformMac/MacInput.swift:10:public extension PlatformInput {
packages/PlatformServices/Sources/PlatformServices/PlatformApplication.swift:62:public protocol PlatformInput: AnyObject {

## Owner
module PlatformMac (tgdocs module PlatformMac)
```

List every `monitorLocal` declaration:

```sh
python3 -B tools/tgdocs/tgdocs where monitorLocal
```

```
## Declarations of monitorLocal
packages/PlatformMac/Sources/PlatformMac/MacInput.swift:13:    func monitorLocal(matching mask: NSEvent.EventTypeMask, handler: @escaping (NSEvent) -> NSEvent?) -> PlatformObservation? {
packages/PlatformMac/Sources/PlatformMac/MacInput.swift:34:    func monitorLocal(mask: UInt64, handler: @escaping (PlatformInputEvent) -> PlatformInputEvent?) -> PlatformObservation? {
packages/PlatformServices/Sources/PlatformServices/HeadlessPlatform.swift:218:    func monitorLocal(mask: UInt64, handler: @escaping (PlatformInputEvent) -> PlatformInputEvent?) -> PlatformObservatio…
packages/PlatformServices/Sources/PlatformServices/PlatformApplication.swift:65:    func monitorLocal(mask: UInt64, handler: @escaping (PlatformInputEvent) -> PlatformInputEvent?) -> PlatformObservat…

## Owner
module PlatformMac (tgdocs module PlatformMac)
```

Follow the feature call and the cancel site:

```sh
git grep -n "monitorLocal\|flagsMonitor" -- packages/ChatListUI/Sources/ChatListUI/QuickSwitcher/AltTabSwitcherController.swift
```

```
packages/ChatListUI/Sources/ChatListUI/QuickSwitcher/AltTabSwitcherController.swift:12:    private var flagsMonitor: PlatformObservation?
packages/ChatListUI/Sources/ChatListUI/QuickSwitcher/AltTabSwitcherController.swift:31:        flagsMonitor = Platform.current.input.monitorLocal(matching: .flagsChanged) { [weak self] event in
packages/ChatListUI/Sources/ChatListUI/QuickSwitcher/AltTabSwitcherController.swift:40:        flagsMonitor?.cancel()
packages/ChatListUI/Sources/ChatListUI/QuickSwitcher/AltTabSwitcherController.swift:41:        flagsMonitor = nil
```

Follow the Mac token:

```sh
python3 -B tools/tgdocs/tgdocs where EventMonitor
```

```
## Declarations of EventMonitor
packages/PlatformMac/Sources/PlatformMac/MacInput.swift:45:private final class EventMonitor: PlatformObservation {

## Owner
module PlatformMac (tgdocs module PlatformMac)
```

Find the headless cancellation test:

```sh
python3 -B tools/tgdocs/tgdocs where testObservationCancelsOnce
```

```
## Declarations of testObservationCancelsOnce
packages/PlatformServices/Tests/PlatformServicesTests/PlatformRegistryTests.swift:47:    func testObservationCancelsOnce() {

## Owner
module PlatformServices (tgdocs module PlatformServices)
tests mentioning it: PlatformRegistryTests.swift
```

Compare the scoped input counts, then the clean full scan:

```sh
python3 -B tools/lint-platform --json
```

```
{
  "total": 0,
  "ceiling": 0,
  "files": 0,
  "services": {
    "workspace": {
      "uses": 0,
      "ceiling": 0
    },
    "pasteboard": {
      "uses": 0,
      "ceiling": 0
    },
    "screens": {
      "uses": 0,
      "ceiling": 0
    },
    "cursor": {
      "uses": 0,
      "ceiling": 0
    },
    "haptics": {
      "uses": 0,
      "ceiling": 0
    },
    "sounds": {
      "uses": 0,
      "ceiling": 0
    },
    "notifications": {
      "uses": 0,
      "ceiling": 0
    },
    "file-panels": {
      "uses": 0,
      "ceiling": 0
    },
    "sharing": {
      "uses": 0,
      "ceiling": 0
    },
    "application": {
      "uses": 0,
      "ceiling": 0
    },
    "input": {
      "uses": 0,
      "ceiling": 0
    }
  },
  "packages": {},
  "new": [],
  "fixed": 0,
  "policy": "Owner rule (2026-12-18): platform services (NSWorkspace, NSPasteboard, NSScreen, NSCursor, NSHapticFeedbackManager, NSSound, user notifications, open and save panels, sharing, application state, input and event monitors) go through the PlatformServices protocols (Platform.current) so the app can be ported; only PlatformMac calls them. --update-baseline only lowers ceilings; --accept-new records moved uses without letting a service's total grow.",
  "hint": "Call the protocol instead: Platform.current.workspace, .accessibility, .pasteboard, .screens, .cursor, .haptics, .sounds, .notifications, .filePanels, .sharing, .application, .input (packages/PlatformServices). A service the protocols lack goes into PlatformServices with its AppKit implementation in PlatformMac.",
  "seconds": 1.27
}
```

`python3 -B tools/lint-platform --all --service input` currently lists no remaining input sites. The full scan is:

```sh
python3 -B tools/lint-platform --ci
```

```
platform api: 0 uses outside PlatformMac (ceiling 0)
platform ok
```

The `input` counts match their ceiling of 0, and the full scan prints `platform ok`.

Read: [ARCHITECTURE.md](ARCHITECTURE.md#platform-services), [CONTRIBUTING.md](../CONTRIBUTING.md). Prove: the scoped `input` counts, `python3 -B tools/lint-platform --ci`, and `python3 -B tools/check-markdown-links.py docs/ARCHITECTURE.md docs/HOW_TO.md`.

## Use tgdocs as tools (MCP)

`tools/tgdocs/tgdocs_mcp.py` is a stdio MCP server with the tools `search`, `show`, `how`, `module`, `modules`, `where` and `ios`. It keeps the index loaded between calls and reloads it when the docs or packages change.

- **Claude Code:** `.mcp.json` at the repository root registers it; approve the `tgdocs` server once when Claude Code asks (or in `/mcp`). The tools appear as `mcp__tgdocs__search` and so on.
- **Codex CLI:** add to `~/.codex/config.toml`: `[mcp_servers.tgdocs]` with `command = "python3"` and `args = ["-B", "<checkout>/tools/tgdocs/tgdocs_mcp.py"]`.
- **Dictator or any MCP client:** launch `python3 -B tools/tgdocs/tgdocs_mcp.py` from the checkout and speak newline-delimited JSON-RPC on stdio.

The command line (`tools/tgdocs/tgdocs <command>`) gives the same answers; the server saves the process start and index load per call.

## Write a flow test for a screen

1. For changes to the interface between Loom and Swift follow [FrozenAccountFlowTests.swift](../packages/LoomTelegram/Tests/LoomTelegramTests/FrozenAccountFlowTests.swift). Compile the real document with `LoomTelegramLibraries.registry()` at `.app` trust. Stub the relevant sources and actions in the test.
2. Activate sources, flush updates, trigger handlers and assert state and calls. Give lazy lists a viewport before looking up IDs.
3. Run `tools/tgtest FrozenAccountFlowTests` with your test class. For markup alone use [live review](START_HERE.md#4-fixing-a-ui-bug).

## Profile scrolling or a slow screen

1. Measure in Release builds, never Debug, on an isolated run (`TG_ISOLATED_PROFILE=<name>`).
2. Record a Time Profiler trace (`xcrun xctrace record --template 'Time Profiler' --output <scratchpad>/x.trace --attach <pid>`) and inspect what runs under `CA::Transaction::commit()`.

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

Review the [contributor checklist](../CONTRIBUTING.md) and open a focused pull request against `loom`.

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
