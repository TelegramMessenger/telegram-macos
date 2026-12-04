# How to

Task recipes for coding agents. Each one lists the steps, the files to touch, the docs that hold the details and how to prove the change. `tools/tgdocs/tgdocs how "<task>"` prints the recipe that matches a task; `tools/tgdocs/tgdocs how` lists them all. The rules in [AGENTS.md](../AGENTS.md) apply to every recipe.

## Add a screen, modal or panel

1. Pick the package that owns the feature (`tgdocs modules <word>`, `tgdocs module <Name>`). Create a new package only for a standalone multi-file feature (see "Add a package").
2. In `packages/<Pkg>/Sources/<Pkg>/Loom/`, run `loom new screen <area>.<name>`. It writes `<area>.<name>.loom` with its `.test.loom` and `.mock.json`. The file name is the screen id.
3. Write the document with prelude components (`Card`, `Row`, `SwitchRow`, `Header`, `Footer`), theme tokens and `l10n("Key")` for every visible string. `meta presentation = "modal"` makes it a modal.
4. If it needs app data, declare a library in `packages/LoomTelegram/Sources/LoomTelegram/TelegramLibraries.swift` and implement it in a per-screen `<Feature>LoomLibrary.swift` (see "Add a Loom library function").
5. Register the id in the package's `<Feature>LoomScreens` enum with `LoomScreenRegistry.register("<id>", bundle: .module) { context, _ in … }`. Callers open it with `LoomScreens.open("<id>", context:, presentation:)`. The host has no logic.
6. Add strings, regenerate the accessors and add a flow test.

Read: [START_HERE §5](START_HERE.md#5-creating-a-new-screen), [screens/cheatsheet.md](loom/screens/cheatsheet.md), [screens/registry.md](loom/screens/registry.md), [design/README.md](loom/design/README.md), `loom docs start`.
Prove: a `<Screen>FlowTests.swift` in `packages/LoomTelegram/Tests/LoomTelegramTests` (copy `FrozenAccountFlowTests.swift`), `loom check <id>`, day and night shots (`loom shot <id> out.png --scenario dark`).

## Add a setting or a toggle to a Settings page

1. Find the page: `tgdocs where settings.general` (or the visible title: `tgdocs where "Check Spelling While Typing"`). The General page is `packages/SettingsUI/Sources/SettingsUI/Loom/settings.general.loom`, its library is `generalSettings` (`GeneralSettingsLoomLibrary.swift`).
2. Add a `SwitchRow(title: l10n("…"), on: data.<field>, id: "<field>")` in the right `Card`. The page routes taps through `on toggle(id) { generalSettings.toggle(id) }`.
3. Add the field to the `state data = [...] from generalSettings.state()` default and to the record the source publishes in the library.
4. Store the value: a preference of this Mac goes in `FastSettings` (`packages/InAppSettings/Sources/InAppSettings/FastSettings.swift`); an account-scoped one in the account's Postbox preferences (`InAppSettings`). Handle the new id in the library's `generalSettings.toggle` action.
5. Update the function summaries in `TelegramLibraries.swift` (they are the docs), add the string, and make it findable in settings search (`packages/SettingsUI/Sources/SettingsUI/SettingsSearchableItems.swift`) when users would search for it.

Prove: extend `packages/LoomTelegram/Tests/LoomTelegramTests/GeneralSettingsFlowTests.swift` (the row exists, a tap calls `generalSettings.toggle` with the id). Other pages: `tgdocs module SettingsUI` lists every `settings.*` document and its library.

## Add a Loom library function

1. Check that it doesn't exist: `tgdocs search "<what it does>"` ranks `library/<name>` sections, `loom docs libraries` lists every function.
2. Declare it in `packages/LoomTelegram/Sources/LoomTelegram/TelegramLibraries.swift`: `LoomFunction("name", ["arg"], kind: .source|.action|.async, access: .app, summary: "…")` inside the library, and add a new library, in its own `extension LoomTelegramLibraries { … }` block, to `declarations`. Use the lowest access that works; `public` only for pure, data-free functions.
3. Implement it: app-wide functions (`ui.*`, `navigate.*`, `account.*`) in `telegramLoomLibraries` in `Telegram-Mac/packages-integration/hooks/LoomUIInstall.swift`; per-screen ones in the feature's `<Feature>LoomLibrary.swift` with `libraries.implementSource/implementAction/implement("lib.fn")`. A source returns its cancel closure; per-screen state lives in the closures `make` captures (no globals).
4. Call it from the document after `import <library>`.

Read: [START_HERE §5](START_HERE.md#5-creating-a-new-screen) steps 2–3, [telegram-language-notes.md](loom/telegram-language-notes.md). Find existing ones: `tgdocs where <lib>.<fn>` shows the declaration, the implementation and the callers.
Prove: a flow test that stubs the function and asserts the calls.

## Add a Telegram API read for Loom (`import telegram`)

1. Bindings are generated. Add the TelegramEngine method to `BINDINGS` in `tools/loom-telegram-gen/surface.py` with `api("<area>.<name>", "<permission>", "live"|"once"|"progressive"|"sync", …)`; record fields come from `MODELS` in the same file; `tools/loom-telegram-gen/classification.py` decides what is read-only, sensitive or excluded.
2. Run `tools/loom-telegram-gen/run`. It needs TelegramCore sources: initialise `submodules/telegram-ios` or set `TELEGRAM_ENGINE_SOURCES`. It rewrites `packages/LoomTelegramAPI/Sources/LoomTelegramAPI/TelegramReadSource.generated.swift`, `Telegram-Mac/packages-integration/hooks/LoomTelegramReadBackend.generated.swift`, `LoomTelegramReadModels.generated.swift`, the demo manifest and [engine/telegram-api.md](loom/engine/telegram-api.md). Never edit the generated files by hand.
3. Check with `tools/loom-telegram-gen/run --check` and `tools/loom-telegram-gen/test`, then the package tests listed in telegram-api.md "Verification and performance".

Read: [engine/telegram-api.md](loom/engine/telegram-api.md) (delivery modes, source contract, pagination, permissions). Plugins reach these reads only with the matching `*.read` grant ([plugins/permissions.md](loom/plugins/permissions.md)).

## Port a feature from telegram-ios

1. Find both sides: `tgdocs ios "<feature words>"`, `tgdocs ios <iOS key or strings.X_Y accessor>` or `tgdocs ios <iOS type>`. It prints the iOS files and their nearest `CLAUDE.md` guide, every iOS string mapped to our key, and the macOS screens and modules that already cover the feature. Extend those; never build a second implementation.
2. Read the iOS guide it names and [PORTING_FROM_IOS.md](PORTING_FROM_IOS.md): the concept map (screen patterns, chat bubbles, strings, signals, flags) and the "Don't port bugs" rules. Logic in TelegramCore is shared: call it, don't port it.
3. Write down the state machine and the edge cases from the API before coding; check that the iOS path is the product default (killswitches, Debug Settings, v2 screens).
4. Port the screen as a Loom document (see "Add a screen, modal or panel"), strings with our keys (plurals become `_one`/`_other`), animations with the exact curves from the translation table, and input for macOS (hover, right click, keyboard, resizable windows, 10.13).
5. Write the tests from the spec, not from iOS behaviour.

Read: [PORTING_FROM_IOS.md](PORTING_FROM_IOS.md). Prove: a flow test, day and night shots beside the iOS screenshots, recorded frames or lab numbers for motion.

## Add or change a string

1. Append the key to `Telegram-Mac/en.lproj/Localizable.strings`. The file is UTF-16 with a BOM: use the one-line Python append in [START_HERE §5](START_HERE.md#5-creating-a-new-screen) step 7, never `echo >>`.
2. Use it: `l10n("Key")` in a `.loom`, `L.<group>.<name>` in Swift (the accessor is generated).
3. Run `python3 -B tools/l10n gen` and commit the regenerated `Strings+<Target>.swift` files. CI runs `python3 -B tools/l10n gen --check --check-translations`.

Read: [swift/LocalizationArchitecture.md](swift/LocalizationArchitecture.md). Find a string's uses: `tgdocs where "<visible text>"` or `tgdocs where <Key>`.

## Fix a UI bug in a Loom screen

1. Find the document: `tgdocs where "<text on screen>"`, `loom find "<text>"`, or `tools/tgdev/tgdev screens` in a running Debug app.
2. Edit it live: copy it to the override folder (`~/Library/Application Support/Telegram Loom Screens/<id>.loom`) or edit the checkout file; the open screen reloads. Without the app: `loom shot <id> out.png`.
3. Decide the layer: wrong markup → the `.loom`; wrong or stale data → the library or host Swift; correct markup rendering wrong on several screens → the engine (`packages/Loom`, see "Change the Loom engine").
4. Copy the final source back into the package and commit it. Never commit `.loomb`.

Read: [START_HERE §4](START_HERE.md#4-fixing-a-ui-bug) (layout traps included), [tools/live-reload.md](loom/tools/live-reload.md), `loom docs troubleshooting`.
Prove: a flow-test case that failed before, shots in both themes.

## Fix a crash from a crash report

1. Get the symbolicated report: users send `.ips` files through the in-app crash card to the bot, and the crash service posts the symbolicated text to the crashes channel. For a raw `.ips`, symbolicate it yourself with the build's dSYMs ([CRASH_REPORTS.md](CRASH_REPORTS.md)).
2. Read the crashed thread top down to the first frame in Telegram code. `tgdocs where <TypeOrFunction>` finds its file; `tgdocs where <path>:<line>` prints the lines around it and the owning module.
3. Map the build: the report's version and build number match a beta tag; check out that commit when the lines moved (`git log --oneline -1 <build>`, `git tag --contains`).
4. Typical causes: a background queue releasing UI objects, `inout` exclusivity traps after a move into a package, force unwraps of optional data, an API newer than macOS 10.13 without `#available`. See [START_HERE §9](START_HERE.md#9-common-bugs-and-how-to-avoid-them).
5. Write a test that crashes before the fix (`tgdocs module <Name>` shows the test target and the command to run one class).

## Fix a crash or bug in Swift code

1. `tgdocs where <Symbol>` prints the declaration, the owning module and the tests that mention it (for example `tgdocs where ChatLoomHistoryRowMotion` → `packages/ChatUI/Sources/ChatUI/ChatLoomHistoryRowMotion.swift`, `ChatLoomHistoryRowMotionTests`).
2. `tgdocs module <Name>` gives the module's hooks, dependents and the exact test command.
3. Legacy TGUIKit code gets only the smallest crash or security fix. Engine code (`packages/Loom`) gets a `LoomTests` or `LoomUITests` case.
4. Before deleting "unused" code, grep the `.loom` files, `tools/`, the tests and string-based lookups ([START_HERE §9](START_HERE.md#9-common-bugs-and-how-to-avoid-them)).

## Parse untrusted bytes or add an XPC service

1. Bytes from the network, chats, files, widgets or plugins are parsed only in a sandboxed XPC helper. Extend the matching service first: `tgdocs modules xpc` and `tgdocs module ImageDecodeService` list them with their client packages.
2. A new service copies a small one (`CodeHighlightService`): `Telegram-Mac/<Name>Service/` with `main.swift`, `Info.plist` and `<Name>Service.entitlements`, a server module, a `packages/<Name>XPC` client, an XPC target in `Telegram.xcodeproj` embedded in "Embed XPC Services".
3. Cap input and output sizes, add a watchdog, validate every result in the app, and show a placeholder when the helper fails. Never fall back to parsing in-process.

Read: [START_HERE §10](START_HERE.md#10-untrusted-data-and-xpc-services), [engine/security.md](loom/engine/security.md). Prove: fuzz or malformed-input tests in the client package and a Release smoke run in the real app before shipping.

## Add a package

1. Only for a standalone multi-file feature. Copy `packages/GroupsInCommonUI/Package.swift` (tools 5.9, `.macOS(.v10_13)`, `exclude: ["Loom"]`, the `LoomScreensPlugin`). A package that needs Loom and TGUIKit depends on `SharedCore`.
2. Declare only the modules whose symbols you use. No screen package depends on another screen package; keep feature code out of the hubs.
3. Add it to the `Packages` group of `Telegram.xcodeproj` and link its product to the `Telegram` target. A hot-path package goes in `buildbox/swift-optimization.xcconfig`.
4. App-only code goes through a `<Name>Hooks` struct installed from `Telegram-Mac/packages-integration/hooks/` (see "Reach app-only code from a package").

Read: [AGENTS.md](../AGENTS.md) "Adding a feature" and "Dependencies", [ARCHITECTURE.md](ARCHITECTURE.md). Check with `python3 -B tools/lint-deps` (next recipe).

## Add, remove or break a dependency

1. **Before adding one**, ask whether the code belongs in your package at all. `tgdocs module <Name>` shows the module's kind (hub, screens, library, xpc) and its dependents. A screen package never depends on another screen package, a hub never depends on a feature, and foundation (`FoundationUtils`, `Strings`, `DateUtils`, `ObjcUtils`) and `*XPC` packages never pull in UI.
2. **Declare only what a source file imports.** A manifest with a `deps` array takes one tuple `("Name", "../Name")`. Other manifests take `.package(name: "Name", path: "../Name")` plus `.product(name: "Name", package: "Name")` in the target that imports it. Modules inside `SharedCore` (TGUIKit, TelegramCore, Postbox, SwiftSignalKit, ColorPalette, Localization, ...) come through `SharedCore`: declare `SharedCore`, never the member.
3. **Run `python3 -B tools/lint-deps`.** A new edge to anything other than a hub, `SharedCore`, Loom or a module the target already reaches fails until `tools/lint-deps.allow.json` has `"Target -> Product": "<one-line reason>"`. The reason says what the target uses and why it can't go through a hook. An import you don't declare fails too: declare the module it names (or `SharedCore` for its members) or drop the import.
4. **Removing one:** delete the imports, run `python3 -B tools/lint-deps --fix-unused` (it edits literal entries only and prints the diff), then `--update-baseline` to drop the debt you fixed. It never removes C libraries or submodule packages (they may be there only for linking); a declaration kept only for linking needs an allow entry with that reason. Prove the removal with the package's tests or one Debug app build.
5. **Breaking a dependency on another feature** instead of adding it:
   - To show its screen: `LoomScreens.open("<id>", context:, presentation:)` from Swift, `navigate.<x>()` or `ui.open("<id>")` from a document.
   - To call into it: a `<Name>Hooks` struct of closures in your package, installed from `Telegram-Mac/packages-integration/hooks/` (next recipe), an app action (`AppActions.perform`), or a closure on `FeatureNavigationHooks` in `InputDataUI` when several packages need the same call.
   - To share a type: move it down into a small library package that both can import, not into a hub.

Debt that existed when the rules arrived is listed in `tools/lint-deps.baseline.json`; `--all` prints it. `--update-baseline` only ever shrinks it, and `--update-baseline --accept-new` (new debt) needs the owner's review. `--json` gives the full report.

Read: [AGENTS.md](../AGENTS.md) "Dependencies". Prove: `python3 -B tools/lint-deps --ci` prints `deps ok` (CI runs the same command).

## Reach app-only code from a package (hooks and app actions)

- **Hooks:** declare `public struct <Name>Hooks` with closures in the package and a static `install`/`shared`; install it from `Telegram-Mac/packages-integration/hooks/<Name>HooksInstall.swift`, called at launch. `tgdocs where <Name>Hooks` shows the struct and its installer.
- **App actions:** for one call, declare a key in the package (`static var featureVerb: Self { .init("feature.verb") }` in an `AppAction` extension) and register the handler in `Telegram-Mac/packages-integration/hooks/AppActionsInstall.swift` with `AppActions.register(.featureVerb)`. Call sites use `AppActions.perform(.featureVerb, context)` with a fallback.
- Never import another screen package, `AccountContext` or app singletons from a package.

Read: [screens/registry.md](loom/screens/registry.md) "App actions", [AGENTS.md](../AGENTS.md) "Adding a feature".

## Open another feature's screen

- From a document: `navigate.<x>()` or `ui.open("<id>")`.
- From Swift: `LoomScreens.open("<id>", context:, presentation:)`, `FeatureNavigationHooks`, or the feature's hooks or app action. Never by importing the other screen package.

Read: [screens/registry.md](loom/screens/registry.md), [START_HERE §5](START_HERE.md#5-creating-a-new-screen) step 6.

## Run a package's tests

1. `tgdocs module <Name>` prints the test targets, their classes and the exact command, for example `tgdocs module ChatUI`. `tools/tgprecommit` lists the test commands for every module and screen a change touches (`--run-tests` runs the `swift test` and test-cache ones).
2. Packages with `Tests/run-tests.sh` (ChatUI, ChatListUI, …) run through xcodebuild: `packages/ChatUI/Tests/run-tests.sh -only-testing:ChatUITests/<Class> -derivedDataPath <scratchpad>/dd-chatui`. They need the core artefacts: a warm slot or `tools/wt-warm.sh --link`.
3. Loom and the flow tests run through the test cache: `../loom-ui-refactoring/tools/testcache.sh "$PWD" -- --filter <Class>`, and `--affected` before pushing. Never a bare `swift test` on `packages/Loom` as a pre-push check.
4. Other packages: `swift test --package-path packages/<Name> --filter <Class>`; packages that reach TelegramCore need `submodules/telegram-ios` (`tools/wt-warm.sh --link`).

Read: [START_HERE §7](START_HERE.md#7-testing).

## Check a change before committing

1. **Typecheck in seconds:** `tools/tgcheck --changed` typechecks every Swift target you touched (or `tools/tgcheck <package|target|file>`) with `swiftc -typecheck` against the modules an earlier Debug build left in DerivedData: about 2 s for a small package, 25 s for SettingsUI, instead of an app build. It picks the newest DerivedData that has every dependency (`tools/tgcheck --list-dd`; `--dd <DerivedData>/Build` to choose). Errors about a dependency's API mean that DerivedData is older than the tree. `tools/tgcheck --app` typechecks the app target (`Telegram-Mac/`) in about 35 s with the command the last Debug build used, in the debug flavour and the release flavours CI compiles (beta, stable, appstore); `--changed` runs it when app files changed. Code under `#if !DEBUG`, `BETA`, `STABLE`, `APP_STORE` or `HARNESS` compiles only in CI, so a green Debug build doesn't prove it: `--flavour release` (or `all`, or a list such as `appstore,harness`) checks packages and the app with those conditions.
2. **The pre-commit checklist:** `tools/tgprecommit` (staged files, else uncommitted ones; `--base origin/beta` for a branch) checks forbidden files (`.loomb`, symlinks, moved submodule pointers), comments in added Swift and `.loom` lines, the UTF-16 strings file, stale localization accessors, the dependency lint (lint-deps) when it exists, Loom host logic (`lint-hosts.py`), package manifests, markdown links and doc paths, then prints the tests that cover the change. `--typecheck`, `--1013` (the x86_64 macOS 10.13 build, `tools/tgcheck --1013 <package>`), `--run-tests` (the `swift test` and test-cache commands it lists) and `--quick` (skip the 20 s localization check).
3. **Slash commands** in `.claude/commands`: `/check`, `/land`, `/port-from-ios`, `/fix-crash`, `/add-setting`, `/create-controller` (a screen) and `/localization` (`//TODOLANG` markers).

## Use tgdocs as tools (MCP)

`tools/tgdocs/tgdocs_mcp.py` is a stdio MCP server with the tools `search`, `show`, `how`, `module`, `modules`, `where` and `ios`. It keeps the index loaded between calls and reloads it when the docs or packages change.

- **Claude Code:** `.mcp.json` at the repository root registers it; approve the `tgdocs` server once when Claude Code asks (or in `/mcp`). The tools appear as `mcp__tgdocs__search` and so on.
- **Codex CLI:** add to `~/.codex/config.toml`: `[mcp_servers.tgdocs]` with `command = "python3"` and `args = ["-B", "<checkout>/tools/tgdocs/tgdocs_mcp.py"]`.
- **Dictator or any MCP client:** launch `python3 -B tools/tgdocs/tgdocs_mcp.py` from the checkout and speak newline-delimited JSON-RPC on stdio.

The command line (`tools/tgdocs/tgdocs <command>`) gives the same answers; the server saves the process start and index load per call.

## Write a flow test for a screen

1. Copy `packages/LoomTelegram/Tests/LoomTelegramTests/FrozenAccountFlowTests.swift`. Its first lines list the behaviours it asserts.
2. Compile the real `.loom` with `LoomTelegramLibraries.registry()` and `trust: .app`, stub every function, call `runtime.flush()` after a source update, find elements by `style.id`, call handlers, assert the calls and state.
3. Lazy list rows exist only near the viewport: give the runtime a viewport or scroll before looking rows up.
4. Quick checks without Swift: a `<id>.test.loom` fixture next to the screen, run by `loom test <id>` ([tools/cli.md](loom/tools/cli.md)).

## Prove a screen migration changes nothing

Before editing a presenter, save its commit and run the proof from the worktree. Initialize `packages/Loom` and `submodules/telegram-ios` first. The runner builds a Swift package and uses the pinned SwiftSignalKit from telegram-ios.

```sh
base=$(git rev-parse HEAD)
tools/loom-equiv record premium.privacy_upsell business.timezones --base "$base"
tools/loom-equiv check premium.privacy_upsell business.timezones --base "$base"
```

`check` also records a missing golden. It compiles the base document, prelude, registry, presenter, localization sources and pinned engine from Git, then checks the working files. It exits nonzero on a difference or a setup failure. JSON lives under `.build/loom-equiv/{goldens,current}`. The tool prints the golden path. Use `record --export tools/loom-equiv-support/goldens` to keep compressed reference JSON in Git. The two pilots include these references. `check` reuses a matching base, fixture, toolchain and macOS version. `tools/loom-equiv diff BEFORE.json AFTER.json` compares plain or gzipped snapshots by fixture, element and argument.

- **Swift text to `l10n()`.** Run the old generated `L` accessor with the same inputs on the base. For text shown by Swift after a tap, record the delivered notice as an effect. The Premium fixture completes the privacy request after the dismissal call.
- **Derived field to raw model.** Keep model examples common to both sides. Extract a pure presenter with explicit locale, time zone and clock inputs, or invoke the existing production library with model values directly. Register the Swift sources that exist on both revisions in `PRESENTERS` in `tools/loom-equiv`. For example, `business.timezones` uses `("Business", "BusinessUI", ["BusinessTimezonesLoomLibrary.swift"])`. In `tools/loom-equiv-support/Business/Examples.swift`, `businessExamples() -> [ScreenExample]` imports and uses `BusinessFixture`. Sibling Swift files compile with the production presenter and generated strings. The Business adapter invokes the actual source and result callback for each revision. The base supplies formatted zones and the head supplies raw zones. Keep the outward action arguments identical. A typed fixture gets its formatting environment from `ScreenObservations.environment`.
- **Data-only screens.** Pass `--fixtures DIR` with a `DIR/<screen>.json` array. For `calls.joinvoicechat`, an example is `[{"name":"one","state":{"participants":1},"events":{"primary":[]}}]`. The optional `functions` object maps qualified source, pure or async names to fixture values. For a presenter migration, exercise the production Swift that creates those values. Use `FixtureDomain` for `CaseIterable` enums, booleans, list sizes, text, plural counts and dates across New Year.
- **Coverage.** Each example runs at 320 and 480 points in Day and Night, in UTC and Los Angeles, in English and Russian. The bundled Russian catalog covers plugin strings. The pilots use English fallback there. Supply a fuller pack with `--russian-strings FILE`. Every tap handler needs a unique id and runs directly in a fresh runtime. Named events cover keyboard and host callbacks. The proof covers the realized document tree, measured frames, action arguments and modeled effects. Native host chrome, animation timing, live services and unscripted gestures need their own flow or lab tests.

## Profile scrolling or a slow screen

1. Measure in Release labs, never Debug: `loom-bench` for engine changes, `screen-lab` for real hosts (chat history, chat list, members, gifts).
2. A/B against the base with base-vs-base noise: `python3 -I tools/screen-lab/scroll-gate.py <base-bin> <new-bin> --noise aa.json …`.
3. Record a Time Profiler trace of `screen-lab --listbench-side history1000 loom --wheel-scroll` and read what runs under `CA::Transaction::commit()`; `wheelCACommitsPerFrame` should be 1 or less.
4. Read [engine/optimization-backlog.md](loom/engine/optimization-backlog.md) before trying an idea: rejected ones (Metal rendering, flattened rows) are listed with numbers.

Read: [START_HERE §8](START_HERE.md#8-performance-rules), [engine/performance.md](loom/engine/performance.md).

## Find a memory leak or growth

1. `SCREENLAB_HOLD=<s>` pauses screen-lab at the measured point; run `leaks <pid> --outputGraph=<file>.memgraph`.
2. In the app, `-PerfLab active-use` checks the 100 MB goal and `-PerfLab session-soak` finds growth over time ([perflab/README.md](perflab/README.md)).
3. Typical causes: strong captures in signals, observers and timers never removed, unbounded caches ([swift/MemoryAndLifetimes.md](swift/MemoryAndLifetimes.md)).

## Add a message kind to the chat history

Extend the closest `ChatCompact*Item` factory or add a `ChatHistoryMessageRow`, add it to `prepareEntries` before the service and fallback steps, route it in `compactCandidate`, reuse a drawn `chat.history.drawn.*` component, add a `chatbubbles` variant to screen-lab and check `SCREENLAB_COMPACT_GOLDEN=check`.

Read: [START_HERE §2](START_HERE.md#2-chat-history-and-message-bubbles). Module: `tgdocs module ChatUI`.

## Change the Loom engine

1. Engine code is the `packages/Loom` submodule (`TelegramMessenger/Loom`). Commit inside it on a branch, push there, then stage `git add -- packages/Loom` in Telegram and commit the gitlink.
2. Every engine fix comes with a `LoomTests` or `LoomUITests` case, an announcement in `../loom-ui-refactoring/announcements/` when shared behaviour changes, and the regression sentinel before pushing.
3. Measure with loom-bench first.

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

Documents name images; the app maps names to images in `loomNamedImages` in `Telegram-Mac/packages-integration/hooks/LoomUIInstall.swift` (`"icon.<name>": { icons.<theme_icon> }`, from `TelegramIconsTheme`). Add the name there, then use `Image("icon.<name>")`. Native content that is not an image comes from a `Media("<prefix>:…")` factory.

Read: [START_HERE §1](START_HERE.md#1-architecture) "Context", [telegram-language-notes.md](loom/telegram-language-notes.md).

## Check macOS 10.13 availability

Local builds use `MACOSX_DEPLOYMENT_TARGET=12.0`, so they don't prove availability. `tools/tgcheck --1013 <package, target or file>...` runs the CI-equivalent build below for the targets you name or touched. Reproduce CI with the Command Line Tools toolchain in the package folder: `DEVELOPER_DIR=/Library/Developer/CommandLineTools xcrun swift build --target <T> --triple x86_64-apple-macosx10.13 --scratch-path <scratchpad>/<pkg>-1013`. Gate newer APIs with `#available` and a fallback; never "fix" a deprecation warning by switching to a newer API.

Read: [START_HERE §7](START_HERE.md#7-testing) "App builds", [XCODE27.md](../XCODE27.md).

## Land a change

1. Work in your own worktree. Commit as `tmacos` with an empty email in Dubai time (`TZ=Asia/Dubai git -c user.name=tmacos -c user.email= commit`), explicit paths, no `.loomb`, no co-author lines.
2. Check that no pin moved and no submodule became a symlink (the commands in START_HERE §11).
3. Push through the queue: `TELEGRAMMACOS=<worktree> bash tools/push-worktree.sh <sha>…` from `../loom-ui-refactoring`. Never force-push.

Read: [START_HERE §11](START_HERE.md#11-landing).

## Ship a beta

Follow [SHIPPING_BETA.md](SHIPPING_BETA.md): bump the build number with a `Changelog:`, show the notes from `python3 -I buildbox/beta-notes.py .` to the owner and push `beta` only after they confirm. A push that only edits `.loom` screens ships as a Loom update without an app build.

## Show a design mockup in the Debug app

Read [tools/mockups.md](loom/tools/mockups.md): mockups are Loom documents with fake data (`import mock`), opened and shot with `tools/tgdev/tgdev`.

## Drive the running Debug app

`tools/tgdev/tgdev open/wait/click/type/shot/tree/screens` against a Debug build started with `TG_ISOLATED_PROFILE=<name>` ([tools/dev-inspector.md](loom/tools/dev-inspector.md)). Never run the app on the owner's profile.

## Model a lifecycle or state machine

Start/stop, request/response, retry, timers, calls, recording, playback and payments follow the patterns in [STATE_MACHINES.md](STATE_MACHINES.md); UI state with SwiftSignalKit is in [swift/StateWithSignals.md](swift/StateWithSignals.md), and subscriptions and lifetimes in [swift/MemoryAndLifetimes.md](swift/MemoryAndLifetimes.md).

## Design a new or changed UI

`loom docs design` prints the measured tokens and compiled snippets; [design/README.md](loom/design/README.md) covers modal anatomy, settings pages, empty states, colours and spacing. Use prelude components before custom layout.

## Find the code behind something

`tgdocs where "<visible text>"`, `tgdocs where <screen.id>`, `tgdocs where <lib.function>`, `tgdocs where <Type>`, `tgdocs where <prefix>:`. The iOS implementation of a feature and its macOS counterpart: `tgdocs ios "<feature, key or iOS type>"`. The full guide is [FINDING_CODE.md](FINDING_CODE.md).

## Avoid the common bugs

The symptom → cause → rule list is [START_HERE §9](START_HERE.md#9-common-bugs-and-how-to-avoid-them): hosted views outside a window, missing height notes, CA commits split across transactions, "unused" code with side effects, 10.13 availability, stale string accessors, guessed modifiers, symlinked gitlinks, background deinit, lazy rows in tests, union merges and pushing on failing tests.
