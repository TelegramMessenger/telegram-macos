# Start here

The onboarding guide for coding agents. Read it once before your first task. It covers how the app is built, how to find the code behind anything on the display, and how to fix, create, test, measure and land UI. It also lists the performance rules and the bugs agents keep making. Deeper documents are linked from each section.

The short version:
- Almost every screen is a declarative `.loom` document. The `LoomScreensPlugin` build step compiles it to `.loomb`, and the Loom engine (`packages/Loom`) renders it with Core Animation layers. Register screens by ID. Swift libraries supply raw data and run side effects.
- Legacy UI (in LoomNative, LoomAppKit and InputDataUI) still exists as the window, navigation and modal infrastructure that Loom hosts stand on and as native views that Loom hosts (text input, switches, players, some message parts). `InputDataController`, `GeneralRows` and the legacy `TableView`, `TableRowItem` and `TableRowView` are gone.
- Before any UI work, read [loom/design/guidelines.md](loom/design/guidelines.md): what good and bad UI look like here (layout, motion, glass), the anti-patterns agents keep shipping, copy-ready [snippets](loom/design/snippets.md) and the self-review checklist to run before showing UI to a person.

Paths and commands start at the repository root unless stated otherwise. Replace angle-bracket placeholders before running commands.

## Agent quickstart

From the checkout, run `git submodule update --init -- packages/Loom` and `export PATH="$PWD/tools/loom:$PWD/tools/tgdocs:$PWD/tools/tgdev:$PATH"`. The first `loom` call builds `loomc-telegram` in Release (a few minutes). Later calls start at once. The examples below exercise the CLI without opening Telegram. For markup edits use [the live loop](#4-fixing-a-ui-bug) instead.

```sh
loom find "Your Account is Frozen"          # visible text → string key → .loom file → host
loom check settings.developer               # compile and lint one screen (or a folder)
loom test settings.developer --json         # run its fixture tests
loom shot settings.developer --scenario dark developer.png
loom profile settings.developer --scenario dark --json
loom docs                                   # the embedded language docs: loom docs start, state, lists, recipes, …
```

For everything else, start with `tools/tgdocs/tgdocs`: `search "<words>"` ranks every doc in the repository, the module cards and the task recipes ([HOW_TO.md](HOW_TO.md)); `how "<task>"` prints a recipe; `module <Name>` describes any package from its sources (dependencies, dependents, screens, libraries, hooks, tests and how to run them); `where "<text, key, screen id, lib.function, Type>"` finds the code behind it. It is offline, answers in about 0.1 s from a cache in `.build/tgdocs`, and takes `--json`.

Use `loom help` for commands and `loom tree settings.general` for a screen’s element tree. See the [CLI guide](loom/tools/cli.md) for fixture syntax and diagnostics.

## 1. Architecture

### The app target and the packages

| Where | What |
|---|---|
| `Telegram-Mac/` | The thin app target: launch (`app/`), the concrete `AccountContext` (`account/`), hook installers and bridges (`packages-integration/hooks/`), the XPC helper services (`<Name>Service/`), strings (`en.lproj/Localizable.strings`). |
| `packages/` | Swift packages. Every feature and screen lives in one, usually a `*UI` package (`SettingsUI`, `ChatUI`, `StarsUI`, …). |
| `packages/Loom/` | The engine from the `TelegramMessenger/Loom` submodule, including `LoomCore`, `LoomCompiler`, `LoomUI`, `LoomTools`, `Loom2D`, `Loom3D`, `LoomAudio` and `loomc`. |
| `packages/LoomTelegram/` | Telegram's host profile: `Resources/prelude.loom` and `Resources/families/*.loom` (Telegram components, split by contract family), `Resources/TelegramLibraries.json` (library declarations), `Plugins/LoomScreensPlugin` (compiles each package's `Loom/` folder at build time), and the flow tests. |
| `packages/LoomTelegramCLI/` | The `loomc-telegram` executable behind `tools/loom/loom`, including Loom Developer commands. |
| `packages/InputDataUI/` | Loom screen hosts and their infrastructure, including `LoomScreens.open`, `LoomScreenRegistry`, `LoomScreenController` (+ extensions), `LoomScreenModal`, and `LoomEmbeddedScreen`. |
| `packages/FeatureNavigation/` | Typed navigation actions and shared feature hook contracts (`FeatureNavigationHooks`, file panels, hidden chats, peer avatars, scene effects, Lottie render hooks). |
| `packages/LoomStore/` | `import store`: a document's own key-value data in the account database ([engine/storage.md](loom/engine/storage.md)). |
| `tools/` | `loom/` (CLI, `compile-screens.sh`), `tgdev/` (Dev Inspector CLI), `l10n` (string accessors), `tgdocs/` (docs and module index). |

### Loom in one picture

```
<area>.<screen>.loom ──LoomScreensPlugin (build time)──▶ <area>.<screen>.loomb  (a build product in the package bundle, never committed)
                                         │  LoomScreenSource.bundled(id:bundle:)   (no compilation at run time)
                                         ▼
LoomScreens.open → LoomScreenRegistry ─▶ LoomScreenController / LoomScreenModal ─▶ LoomView
                                         │
            LoomRuntime (state slots, sources, handlers) ─▶ LayoutEngine ─▶ Renderer ─▶ CALayers
                                         ▲                                     + hosted native views and layers
            LoomLibraries: the functions a document calls (`import ui`, `import account`, per-screen libraries)
```

- **Document.** One screen is one file: `packages/<Package>/Sources/<Package>/Loom/<id>.loom`. The file name is the screen id (`settings.archive`, `passkeys.frozenaccount`). The package target has `exclude: ["Loom"]` and `plugins: [.plugin(name: "LoomScreensPlugin", package: "LoomTelegram")]`. The language is documented in the binary (`loom docs start`, then `state` and the topic for your task; source in [packages/Loom/Sources/LoomCompiler/Docs](../packages/Loom/Sources/LoomCompiler/Docs/start.md)). The Telegram side is in [telegram-language-notes.md](loom/telegram-language-notes.md), and the components (`Card`, `Row`, `SwitchRow`, `Header`, `Footer`, …) are in [prelude.md](../packages/LoomTelegram/Sources/LoomTelegram/Resources/prelude.md).
- **State slots are the contract.** `state x = …` slots are what the host sets. `state x = … from lib.source()` follows live data. `on name(args) { … }` handlers receive replies and events, and `emit(…)` sends events to the host.
- **Libraries.** The [catalog](../packages/LoomTelegram/Sources/LoomTelegram/Resources/TelegramLibraries.json) declares available calls. Prefer shared libraries. See [where the logic goes](#where-the-logic-goes) before adding a binding.
- **Context.** `telegramLoomContext` in `Telegram-Mac/packages-integration/hooks/LoomUIInstall.swift` connects the theme, strings and images. Use the shared components and their semantic roles in documents.
- **Hosts.** Register the ID with `LoomScreenRegistry`. Callers use `LoomScreens.open` and the host presents the document. See [§5](#5-creating-a-new-screen).
- **Trust.** Each document runs at a trust level and each library function has an access level ([glossary](#14-glossary)).

The pipeline, renderer, native controls and safety model are in [engine/architecture.md](loom/engine/architecture.md).

### What is still legacy

- **Hosted native views.** Loom places native views over its layers where it needs AppKit: `LoomInputControl` with `TGModernGrowingTextView` for `TextField`, players, maps, Lottie, and `Media("<prefix>:…")` elements whose view or layer comes from a host factory.
- **Chat history and profile items.** History and profile rows are `HostedRowItem` / `HostedRowView` models in `HostedRows`, which measure and prepare layout. Loom draws most chat rows directly (section 2).
- **Navigation chrome.** InputDataUI binds tab lifecycle and readiness to `LoomSections` through `ui.section-lifecycle`. LoomNative hosts pages with `LoomScreenHost` and `LoomNavigationHost`. Loom's `LoomNavigation` drives transitions and swipe back. The `navigation.bar` document renders `NavigationBarSurface` and `NavigationBarContent` from the page's data and actions.
- **Modals and popovers.** Use [registered screens](#5-creating-a-new-screen). InputDataUI supplies `modal.chrome.loom` for modal headers and footers. `LoomPopovers` anchors popovers.

### How to tell which is which

- **In a Debug build:** press ⌘⌥L. If the front screen is Loom, the editor opens on it with its id in the title and its current state. Otherwise you get a menu of bundled screens.
- **With the Dev Inspector:** `tools/tgdev/tgdev screens` lists the visible Loom screens with their ids, and `tgdev tree` lists their elements ([tools/dev-inspector.md](loom/tools/dev-inspector.md)).
- **In the editor's Tree tab:** every element with its kind, `#id`, frame and layer count. A `Media` node is a hosted native view or layer. Loom draws everything else.
- **In code** search for the document ID with `tools/tgdocs/tgdocs where passkeys.frozenaccount` to see registrations and callers.

## 2. Chat history and message bubbles

### From history entry to row

1. `prepareEntries` (`ChatHistoryPipeline.swift`) turns each `ChatHistoryEntry` into an item off the main thread. The `ChatCompact*Item` factories handle messages (text, media, audio, sticker, location, attachment, service card, card). Structural items cover the unread marker, date and topic separators, spacers and headers. Then come service rows, and finally `ChatLoomHistoryItems.fallback` (`ChatCompactUnsupportedItem`, or an empty item). Each factory checks message content, chat mode and chrome, and measures layout for its row.
2. `ChatLoomHistoryListHost` mounts the bottom-anchored list. It connects scroll, selection and sticky headers to `ChatLoomHistoryModel`. The Loom list owns scrolling.
3. [ChatHistoryListPublication.swift](../packages/ChatUI/Sources/ChatUI/ChatHistoryListPublication.swift) sends keyed rows to [chat.history.list.drawn.loom](../packages/ChatUI/Sources/ChatUI/Loom/chat.history.list.drawn.loom). Loom's `LoomReversedTableBatch` builds full and incremental updates. [ChatHistoryListResources.swift](../packages/ChatUI/Sources/ChatUI/ChatHistoryListResources.swift) supplies row data and media as rows enter the viewport. [ChatHistoryListBindings.swift](../packages/ChatUI/Sources/ChatUI/ChatHistoryListBindings.swift) connects the table to its host. Follow input and row actions in [ChatHistoryListInteraction.swift](../packages/ChatUI/Sources/ChatUI/ChatHistoryListInteraction.swift). A native row mounts through `Media("chathistory:<key>")` in [ChatHistoryListBindings.swift](../packages/ChatUI/Sources/ChatUI/ChatHistoryListBindings.swift).
4. [chat.history.header-texts.loom](../packages/ChatUI/Sources/ChatUI/Loom/chat.history.header-texts.loom) measures the localized text and returns the row height and frames. [chat.history.header.frames.loom](../packages/ChatUI/Sources/ChatUI/Loom/chat.history.header.frames.loom) shares the geometry with separator layout. The `HistoryHeader` and `UnreadSeparator` contracts draw those frames.

### Finding the path a message takes

- In the Debug editor or `tgdev tree`, a whole-row `chathistory:` Media node is a hosted row. A drawn row has a Loom element subtree.
- Start scroll, anchor and sticky-header fixes in `ChatLoomHistoryListHost` or `ChatLoomHistoryModel`. For a drawn bubble, trace its prepared geometry from the compact item into the `chat.history.drawn.*` component. Row actions go through `ChatHistoryRowActions` and `ChatInteraction`.

### Proving a history fix

- **Tests.** See `packages/ChatUI/Tests/ChatUITests`. Prepare [native dependencies](../INSTALL.md) and [generated sources](#suites-and-visual-verification) first. Run `packages/ChatUI/Tests/run-tests.sh -only-testing:ChatUITests/ChatLoomHistoryModelFlowTests -derivedDataPath <scratchpad>/dd-chatui MACOSX_DEPLOYMENT_TARGET=12.0`, replacing the class as needed. Add a case that fails before the fix.
- **Visual check:** verify rendered rows and scroll behaviour in an isolated Debug app (`TG_ISOLATED_PROFILE=<name>`) with `tools/tgdev/tgdev shot` and `tgdev tree`, or with package snapshot tests.

### Adding a message kind

1. Extend the closest `ChatCompact*Item` factory, or add an item that conforms to `ChatHistoryMessageRow`. Put its admission checks in the factory and add it to the chain in `prepareEntries` before the service and fallback steps. Prepare text and geometry with the existing compact layout helpers.
2. Route it in `compactCandidate`, reuse a drawn component and the shared action routing, and cover hit regions, selection, accessibility and any native media controls.
3. Add unit and snapshot test coverage in `packages/ChatUI/Tests/ChatUITests` covering bubble and list modes, width changes and row interactions, and verify visually in day and night themes with `tools/tgdev/tgdev shot` in an isolated Debug app (`TG_ISOLATED_PROFILE=<name>`).

## 3. Finding the screen behind something on the display

**From visible text** run `tools/tgdocs/tgdocs where "Your Account is Frozen"`. The English key `FreezeAccount.Title` appears in more than one document. Use the ID of the screen you see.

**From a screen ID** run `tools/tgdocs/tgdocs where passkeys.frozenaccount`. Follow its imports with `tools/tgdocs/tgdocs where account.config` or `tools/tgdocs/tgdocs where app.fullDate`. See [FINDING_CODE.md](FINDING_CODE.md) for stack lines and symbols.

**In a running Debug build.**
- `tools/tgdev/tgdev screens` prints the visible Loom screen ids; `tgdev tree` prints the element tree with ids, frames and text; `tgdev shot` saves a PNG ([tools/dev-inspector.md](loom/tools/dev-inspector.md)).
- ⌘⌥L opens the front Loom screen in the editor (`Telegram-Mac/packages-integration/hooks/LoomDebugPreview.swift`). Its **Tree** tab lists the elements, and selecting a node outlines it and moves the caret to its source. Inspect (or ⌥-hover and ⌥-click) jumps from a pixel to its code ([tools/editor.md](loom/tools/editor.md)).
- **Settings > Developer > Loom**: Loom Developer in every build ([tools/loom-developer.md](loom/tools/loom-developer.md)): add-on projects, Telegram's screens edited as overrides and applied live, the Loom demos (downloaded from GitHub on request) and the library, in one workspace; CI builds read the screens' sources from the `loom_macos` channel. Reset Loom Permissions is in every build too; Mockups and Reset Loom Overrides are Debug only. Code that uses the Telegram account runs only after a permission sheet ([tools/editor.md](loom/tools/editor.md)).

**Embedded pieces.** Parts of big screens are documents too (`chat.header.title`, `chat.input.send`, `peer.info.rows`, `main.tabbar`). Native content in them comes from a `Media("<prefix>:…")` factory; grep the prefix (`grep -rn '"chatlist-activity:' packages`) to find the Swift that draws it.

## 4. Fixing a UI bug

### The loop: edit the .loom, see it live, commit

A markup change takes seconds. Don't build, relaunch, run tests or `loom check` for it.

1. Read the [design guidelines](loom/design/guidelines.md) and [snippets](loom/design/snippets.md). Start the last Debug build from this checkout with a dedicated `TG_ISOLATED_PROFILE` of up to 32 lowercase letters, digits or dashes. Use that same profile for every [Dev Inspector](loom/tools/dev-inspector.md) command. Enable Dev Inspector in Settings → Developer.
2. Run `tools/tgdev/tgdev screens` and `tools/tgdev/tgdev windows`. Find the document ([§3](#3-finding-the-screen-behind-something-on-the-display)). Use the numeric window ID for `tools/tgdev/tgdev shot --window <id> -o <file>.png`. Keep before shots for both themes.
3. Edit the checkout file live using [skin contracts](#5-creating-a-new-screen). If changes do not appear, check for an override and verify the source root ([live reload](loom/tools/live-reload.md)).
4. For skin components and tokens select the skin and keep `python3 -B skins/pack.py skins/<skin> --watch` running. For new English keys preserve UTF-16 and run `python3 -B tools/l10n gen`. Both reload live.
5. Capture the result in day and night and run the design checklist. Run the applicable [checks before committing](#verify-before-committing) once, then commit the verified fix. See [§11](#11-landing).

### Markup, library or engine?

- **Fix the `.loom`** when the screen asks for the wrong thing: a wrong inset, a missing `.lineLimit(1)`, a wrong token, wrong logic in a handler.
- **Fix the data source** when raw data is wrong or stale. Keep screen decisions in Loom.
- **Fix the engine** in `packages/Loom` when correct markup renders incorrectly. Add a failing `LoomUITests` or `LoomTests` case first.
- For legacy speed, memory, flicker or bug fixes supply a test or measurement. New UI belongs in Loom.

### Layout traps

- `.frame(…).padding(…)` puts the padding inside the frame. Use `.margin()` or pad first. Never add `.padding(bottom: 1/2/3)` to make a `Text` taller: a text box is already as tall as its layout.
- **Native elements sit above Loom layers.** Text fields, switches and `Media` views are subviews of the `LoomView`. A card's `.clip()` and corner radius don't clip them, and Loom content drawn "over" them is under them unless it is marked `.aboveNatives()`.
- **A `Media` view redraws only when its element changes.** State it depends on (selection, theme) must be part of its name.
- **Modal content starts at 46 pt** (`LoomScreenModal.contentTopInset`). Don't add inset overrides, modal subclasses or new `meta` keys to make a screen fit; ask for an engine change when a component is missing.

More: [cheatsheet.md](loom/screens/cheatsheet.md) "Mistakes reviewers keep fixing", and `loom docs troubleshooting`.

## 5. Creating a new screen

Read [AGENTS.md](../AGENTS.md), the [design guidelines](loom/design/guidelines.md) and the closest [snippet](loom/design/snippets.md) first. From the root, run `tools/tgdocs/tgdocs modules settings` and `tools/tgdocs/tgdocs module SettingsUI` with your feature and package. Choose an existing target that uses `LoomScreensPlugin`. See [SettingsUI's manifest](../packages/SettingsUI/Package.swift) for the `Loom` exclusion and plugin.

### Start with the document

With the [quickstart](#agent-quickstart) PATH, run `loom new screen demo.send` in `packages/<Pkg>/Sources/<Pkg>/Loom/`. Substitute an unused ID. The command writes `demo.send.loom`, `demo.send.mock.json` and `demo.send.test.loom` in that directory. Replace the placeholder text, mock state and sample assertion together. Run the remaining commands from the repository root.

Compose [skin contracts](../packages/LoomTelegram/Sources/LoomTelegram/Resources/contracts.json) and [prelude components](../packages/LoomTelegram/Sources/LoomTelegram/Resources/prelude.loom). Use semantic roles such as `Label(text: title, role: .headline)`. Keep controls, drawing and visual modifiers inside shared components. Never branch on a skin, restyle a contract at its call site or add an NSView. Use a prelude host slot for native input.

If no role fits, follow the [skin architecture](loom/skins/architecture.md). Add the shared component in the matching [family](../packages/LoomTelegram/Sources/LoomTelegram/Resources/families/), its signature, sample, events, IDs, accessibility roles and protection in `contracts.json`, and the [desktop-base implementation](../skins/desktop-base/components/) together.

### Where the logic goes

Keep layout, bindings, actions, formatting, filtering, sorting, grouping, validation and UI state in the document. Use `l10n` for visible text. Preserve UTF-16 in `Telegram-Mac/en.lproj/Localizable.strings`. After key or usage changes run `python3 -B tools/l10n gen` and include the generated accessors ([localization](swift/LocalizationArchitecture.md)).

Check [shared data and actions](loom/screens/app-data.md) first, including `app.*`, `account.*`, `settings.*`, `navigate.*` and `ui.*`. For a missing read or effect, follow [Add a Loom library function](HOW_TO.md#add-a-loom-library-function). Declare it in [TelegramLibraries.json](../packages/LoomTelegram/Sources/LoomTelegram/Resources/TelegramLibraries.json), use the generated typed bindings and shared record and engine-call helpers. Screen Swift only supplies raw TelegramEngine data and performs side effects. Extend TelegramEngine locally for missing operations. Never access Postbox directly, decode arguments by hand or pack records manually. Each existing screen library must stay the same size or shrink. Delete replaced Swift during migration.

### Worked example: the frozen account notice (SettingsUI)

1. [passkeys.frozenaccount.loom](../packages/SettingsUI/Sources/SettingsUI/Loom/passkeys.frozenaccount.loom) sets `meta presentation = "modal"` and builds an `InfoSheet`. It reads `account.config("freeze_until_date")`, formats the deadline with `app.fullDate` and handles the appeal with `navigate.url` and `ui.done()`. It needs no screen library.
2. Register the ID in the package as in [PasskeysLoomScreens.swift](../packages/SettingsUI/Sources/SettingsUI/PasskeysUI/PasskeysLoomScreens.swift) with `LoomScreenRegistry.register("passkeys.frozenaccount", bundle: .module)`. Check that `installLoomScreens()` in [AppActionsInstall.swift](../Telegram-Mac/packages-integration/hooks/AppActionsInstall.swift) includes the registrar. Keep the host free of logic.
3. Open the ID from Swift with `LoomScreens.open("passkeys.frozenaccount", context: context, presentation: .modal)` as in [ChatListBannerActions.swift](../packages/ChatListUI/Sources/ChatListUI/ChatListBannerActions.swift). From Loom, use an existing `navigate.*` action or `ui.open` as in [settings.general.loom](../packages/SettingsUI/Sources/SettingsUI/Loom/settings.general.loom). Avoid custom factories and cross-feature imports.

### Verify before committing

- Follow [§4](#4-fixing-a-ui-bug) live first. Review day and night shots against the design checklist. Start an incremental Debug build for Swift changes, a new contract signature or a changed skin parent. Keep iterating live while it runs in the background.
- For a changed library interface add or extend a flow test. Run `tools/tgtest FrozenAccountFlowTests` with the relevant class ([example](../packages/LoomTelegram/Tests/LoomTelegramTests/FrozenAccountFlowTests.swift)). See [§7](#7-testing) for Swift changes. Markup alone needs no test run, build, relaunch or `loom check`.
- Run the [pre-commit checks](HOW_TO.md#check-a-change-before-committing) once, including both skin lints. For each changed skin run `python3 -B skins/pack.py skins/<skin> --check`. For shared contracts or skins also run `tools/skins/verify` across all skins. Investigate day and night differences before changing references. Never commit `.tgskin` or `.loomb` files.
- For [Desktop skin fixes](../skins/tdesktop/README.md), state the difference from Telegram Desktop in the commit. Include matching reference, before and after shots in the pull request and explain any intentional differences.

## 6. Lists

- **Use the lazy containers for anything long:** `ScrollView { List(spacing: 0) { for item in items key item.id { … } } }`, `List(.horizontal)` for columns, and `LazyGrid(columns:, spacing:, minCellWidth:, cellHeight:)` for grids ([engine/grids.md](loom/engine/grids.md)). `VStack` and `Grid` build every child.
- **Keys:** every `for` in a list needs `key <expr>`, unique and stable for the item's life. Keys keep a row's element, animate inserts, removes and moves, and serve as scroll anchors. Duplicate keys, shape changes, unkeyed loops and edits of more than half the list fall back to a full set.
- **Deliver big lists from a background queue.** A keyed list slot set off the main thread (a source on a background queue, `LoomView.publish`, `LoomScreenController.set`) is diffed there, and the main thread applies only the keyed ops (`LoomListMerge`).
- **Anchors:** before every update the engine picks an anchor and corrects the offset in the same transaction, so nothing on screen moves. Rows are realised only near the viewport, so code that looks for a row element may find nothing. Page requests must anchor on what the list shows, not on data that arrived but isn't flushed yet. `LoomView.setScrollPosition(LoomScrollPosition(key:offset:))` opens at a row; `ui.reveal(id)` scrolls to a row and flashes it ([engine/list-stability.md](loom/engine/list-stability.md)).
- **Prefetch:** rows within `lazyMargin` (1.5 viewports by default, `meta lazyMargin` per document) are realised, and an idle pass spends at most 1 ms realising more. Host-known heights (`runtime.rowHeightHint`) make offsets exact before rows exist. Change margins only with ListBench numbers.
- **Paging:** `on scrollEnd()` fires once per approach to the end; `meta scrollEndDistance = <pt>` sets the distance.
- **Sticky headers, swipe actions, reorder:** `.sticky(cond)`, `.reveal(leading:, trailing:)`, `for … .onMove { … }` (`loom docs lists`).

## 7. Testing

### Which tests a change needs

Review live changes first. Choose the checks that apply to each part of the change.

| What changed | Run | Don't run |
|---|---|---|
| A screen's markup: `.loom`, its mock, English strings | Nothing. Look at it in the running Debug app (`tgdev shot`) and commit ([section 4](#4-fixing-a-ui-bug)). | `loom check`, `loom test`, flow tests, `compile-screens`, package tests, an app build |
| The contract between a `.loom` and its Swift library (a function added, removed or renamed, other arguments) | That screen's flow test: `tools/tgtest <Screen>FlowTests` | the other suites |
| Swift in a package's library or host code | That package's tests, as `tools/tgprecommit` lists them, plus `tools/tgcheck --changed` | engine suites |
| The engine, `packages/Loom` | Affected `LoomTests` and `LoomUITests` cases | |

For markup alone `tools/tgprecommit` skips test selection. Still run the [skin checks](HOW_TO.md#check-a-change-before-committing) before committing.

### Suites and visual verification

Run `tools/tgtest FrozenAccountFlowTests` for one test class. Substitute the affected class or test target. Use `tools/tgtest --package packages/<Name>` for a whole Swift package.

For Xcode suites prepare the [native build inputs](../INSTALL.md). After updating the iOS pin, refresh generated sources before Xcode resolves packages. With native dependencies already built, run these from the checkout root.

```sh
python3 scripts/prepare-telegram-api.py
python3 scripts/prepare-flat-serialization.py
python3 scripts/prepare-lean-sync-core.py
```

Run one Xcode suite at a time with its package script as in [ChatUI](#proving-a-history-fix).

| Proof | Where | When |
|---|---|---|
| **Flow test** | `packages/LoomTelegram/Tests/LoomTelegramTests/<Screen>FlowTests.swift` (copy `FrozenAccountFlowTests`). Compile the real `.loom` with `LoomTelegramLibraries.registry()` and `trust: .app`, stub every function, call `runtime.flush()` after a source update, find elements by `style.id`, call handlers, assert the calls and state. Cover the user-visible behavior without copying legacy comments. | A screen's contract or a logic fix in its Swift library, not layout or text. |
| **Fixture test** | `<id>.test.loom` next to the screen, run by `loom test <id>` ([tools/cli.md](loom/tools/cli.md)). `expect` can call the document's pure functions: `expect(statusText(["kind": "bot", "count": 3]) == "3 bots")`. | Quick checks of states and taps without Swift. |
| **Fixture cases** | A throwaway XCTest writes the old Swift function's results as JSON lines; `tools/loom/fixtures-to-test cases.jsonl --out <id>.test.loom --check <id>` turns them into one `expect` per case and runs them ([recipe](loom/telegram-language-notes.md#moving-logic-from-swift-with-fixtures)). | Moving formatting, sorting or status logic from Swift into a document. |
| **LoomUITests** | Renderer, list, scroll, override and host behaviour (`ListStabilityHarness` is the list fuzz harness). | Every engine fix. |
| **Package snapshot tests** | Package test targets (`LoomTelegramUITests`, `ChatUITests`, etc.) and `loom shot <id> out.png [--scenario …]` / `tools/skins/verify`. | Headless rendering and visual regression checks. |
| **Dev Inspector** | [Use the isolated Debug profile](loom/tools/dev-inspector.md) with `tools/tgdev/tgdev screens` and `tools/tgdev/tgdev shot --window <id> -o <file>.png`. | Checking visible changes and interactive flows in the real app. |

**App builds.** Run package tests first. Initialize `packages/Loom` as in the quickstart and run `git submodule update --init --recursive -- tools/agent-harness`. For Swift changes requiring live verification use one Debug build at a time with your own DerivedData.

```sh
scripts/xcodebuild-debug.sh -derivedDataPath <scratchpad>/dd MACOSX_DEPLOYMENT_TARGET=12.0 -disableAutomaticPackageResolution build
```

For the unsigned Debug build, see [Contributing](../CONTRIBUTING.md).

**What a fix must prove:**
- a markup-only fix (layout, text, colours in a `.loom`): nothing beyond looking at it in the running app, in the day and night themes;
- a Swift or engine fix: a test that fails without the fix and passes with it (a flow test, a `LoomUITests` case, or a package snapshot test);
- for anything on a hot path, Release numbers (section 8);
- for Swift or engine changes run the [pre-commit checks](HOW_TO.md#check-a-change-before-committing).

## 8. Performance rules

Use Release measurements for performance comparisons and check memory use while scrolling.

### Core Animation

- **One commit per frame.** Every top-level `CATransaction` on the main thread is its own render-server commit; a transaction opened inside an open one joins it. While a list scrolls, `LoomFrameCommit` (`packages/Loom/Sources/LoomUI/FrameCommit.swift`, driven by `FrameClock`) folds layout, raster completions and host image deliveries into the frame's single commit. Host code that changes layers during scrolling goes through `LoomView.performOnScrollFrame { … }`. Never open a separate top-level transaction or call `CATransaction.flush()` in an update path.
- **A multi-step update is one transaction.** When an update moves rows and layers that depend on them (a history merge with floating avatars, a reply flight), wrap all of it in one outer `CATransaction.begin()`/`commit()`, as `ChatLoomHistoryModel.beginMotion`/`endMotion` do. Layers you drop mid-frame are pooled or kept alive past the commit, so the commit doesn't free them.
- **Don't write unchanged layer properties.** Compare with a value you stored (the renderer keeps `modelOpacity`, `modelCornerRadius` and friends in `Layers.swift`) and skip equal writes. Never read a property back from CA to compare.
- **No implicit animations.** `LoomLayer.action(forKey:)` returns `NSNull` unless an animation was declared. Layers you create in host code must not animate implicitly either (null actions or `CATransaction.setDisableActions(true)`). Animate only through `withAnimation`, `.animation` and `.transition` in the document.
- **No CPU drawing inside the commit.** `draw(_:)`, `display()` and `viewWillDraw` of hosted AppKit views run during the commit and can make it run twice. Rasterise ahead of time, off the main thread, and hand finished images to layers. A hosted view that only shows layers sets `wantsUpdateLayer = true` with an empty `updateLayer()`.
- **Images handed to CA are native and decoded off the main thread.** Decode in the XPC services or on a worker (`ImageDecodeXPC`, `ImageDecodeMainDelivery`), never on main. Hand CA its own format so it doesn't convert in the commit: 8-bit BGRA with premultiplied-first alpha (`kCGImageAlphaPremultipliedFirst | kCGBitmapByteOrder32Little`, `NoneSkipFirst` when opaque), the window's display colour space (`currentDisplayColorSpace`), rows aligned to 64 bytes (`(width * 4 + 63) & ~63`, as `ImageDecodeProtocol` does).

### Rows and lists

- **Draw rows in Loom.** Use shared skin contracts. Reuse existing prelude host slots for native input or playback. Never add NSView uses.
- **Lazy lists with keyed rows** for anything long, and keyed updates delivered from a background queue (section 6). A drawn row materialises only the parts it draws; keep `Element` at or under its 592-byte budget.
- **No per-row allocations on the paint path.** Prepare text layout and geometry once in the item, off the main thread (`prepareEntries`), cache it by key and width, and reuse it while scrolling. Don't build formatters, attributed strings, paths or images while painting.
- **Hot state in packages.** Packages check exclusivity at run time. State that is written on hot paths is swapped out of the object, changed and written back, so whole-module optimisation can drop the checks.

### Measuring

- **Release builds, repeated runs.** Measure in Release, never Debug, and compare repeated runs on low load.
- **Profiling a commit:** record a scroll or screen open with `xcrun xctrace record --template 'Time Profiler' --output <scratchpad>/x.trace --attach <pid>` against an isolated app run (`TG_ISOLATED_PROFILE=<name>`), and inspect what runs under `CA::Transaction::commit()`: drawing, image conversion, layout of hosted views.
- **Memory:** attach `leaks <pid> --outputGraph=<file>.memgraph` and `footprint <pid>` against an isolated run (`TG_ISOLATED_PROFILE=<name>`) before and after closing the screen to verify the 100 MB budget and zero leaks. [swift/MemoryAndLifetimes.md](swift/MemoryAndLifetimes.md) covers retain cycles and lifetimes.
- Numbers and budgets: [engine/performance.md](loom/engine/performance.md).

## 9. Common bugs and how to avoid them

- For hosted views with missing sublayers, check attachment to the visible window before relying on layout callbacks.
- When row height changes, invalidate the row measurement and verify the scroll anchor after relayout.
- Check Loom documents, string lookups and hook registration before deleting apparently unused Swift.
- Run localization generation when a target starts or stops using a string. Preserve macOS 10.13 fallbacks.

## 10. Untrusted data and XPC services

- **Rule:** bytes from the network, chats, files, widgets or plugins are parsed only in a sandboxed XPC helper. The app sends bounded input and admits only bounded, validated results (pixel buffers with checked sizes, plain records). It never falls back to parsing in-process when the helper fails, times out or rejects the input: it shows the placeholder.
- **Services** live in `Telegram-Mac/<Name>Service/` (`main.swift`, `Info.plist`, `<Name>Service.entitlements`), each with a server module and a client package: `ImageDecodeService` (`ImageDecodeXPC`: images, GIF frames), `MediaDecodeService` (`MediaDecodeXPC`: WebM, video thumbnails), `AudioDecodeService`, `DocumentService`/`DocumentFastService` (`DocumentXPC`: documents, vCards, SVG), `LottieRenderService` (`LottieRenderXPC`), `CodeHighlightService`, `WidgetService` (`WidgetRenderXPC`, `WidgetEngineXPC`), `LoomAssetService` (plugin assets), `LoomCompileService` (`LoomCompilerXPC`: compiling untrusted `.loom`), `ModelPreviewService` (3D models), `LiveCaptionsService`.
- **Adding parsing:** extend the matching service and its client, with input caps, output caps and a watchdog, and keep the app-side code free of the parser. A new service copies the shape of a small one such as `CodeHighlightService`: `Telegram-Mac/<Name>Service/` with `main.swift`, `Info.plist` and its own `<Name>Service.entitlements`, a server module, a `packages/<Name>XPC` client, an XPC service target in `Telegram.xcodeproj` embedded through the app's "Embed XPC Services" phase (and the share extension's, when it uses it), and a Release smoke run in the real app before it ships.
- **Loom documents from outside** (plugins, widgets, files) are source only, compiled in `LoomCompileService` at `user` or `untrusted` trust. Never accept external `.loomb` (plugin export strips them); the only bytecode from outside the bundle is Telegram's own screen updates, signed with the app's update key for one build ([engine/security.md](loom/engine/security.md#downloaded-first-party-screens-telegram)). Code on document execution paths (decoder, runtime, VM) stays memory-safe Swift; the remaining unsafe constructs are inventoried in [engine/unsafe.md](loom/engine/unsafe.md).
- Security model of Loom documents: [engine/security.md](loom/engine/security.md).

## 11. Landing

Open a focused pull request against `loom`. See [Contributing](../CONTRIBUTING.md).

## 12. Do and don't

- **Legacy UI may be improved.** Speed, memory, flicker and bug fixes in LoomNative's legacy views, legacy controllers and row items are allowed (owner decision, 2026-12-12), each backed by a test or a measurement. New screens still go to Loom.
- **No logic in hosts.** Keep validation, formatting and UI decisions in Loom. Libraries perform side effects.
- **No comments in code** except task markers such as `//TODOLANG` and `//TODOLOOM(<id>)`.
- **Never run the Debug app on the owner's profile.** Always set `TG_ISOLATED_PROFILE=<name>`.
- **`Localizable.strings` is UTF-16.** Never append UTF-8 to it, and regenerate the accessors after changing string usage.
- **Hubs:** keep feature code out of `LoomNative`, `TelegramTheme`, `TelegramContext`, `Localization`, `TelegramUtils`, `InAppSettings`, `InputDataUI`. No `*UI` package depends on another `*UI` package except the hubs and the shared components (`lint-deps` rule `ui_to_ui`).
- **No new meta keys, modal subclasses or inset overrides** to make a screen fit.
- **Build light.** Run package tests first and at most one Debug app build at a time.

## 13. Further reading

- [docs/loom/README.md](loom/README.md): the index of everything Loom.
- `loom docs` (start, state, layout, lists, overlays, input, controls, animation, testing, troubleshooting, recipes, …), [telegram-language-notes.md](loom/telegram-language-notes.md) and [prelude.md](../packages/LoomTelegram/Sources/LoomTelegram/Resources/prelude.md).
- [agents.md](../packages/Loom/Sources/LoomCompiler/Docs/agents.md) documents the Loom agent tools.
- [cheatsheet.md](loom/screens/cheatsheet.md) and [playbook.md](loom/screens/playbook.md): components, host options and component mappings.

## 14. Glossary

| Term | Meaning |
|---|---|
| Trust (`untrusted` < `user` < `app`) | What a document may call. Bundled screens and Debug overrides: `app`. User and agent documents outside Debug: `user`. Widgets in messages and other outside documents: `untrusted`. Checked at compile, load and run time. |
| Access (`public` < `user` < `app`) | The level a library function requires; a document reaches functions at or below its trust. |
| Host | The Swift infrastructure that presents a registered or embedded Loom document. |
| Library / source / action | A named set of functions a document imports. A source keeps a `state … from` slot live; an action has effects; pure functions return values. |
| Prelude | The Telegram components compiled with every app document (`packages/LoomTelegram/Sources/LoomTelegram/Resources/prelude.loom`, the core, and `families/*.loom`, one module per contract family). |
| Override | A Debug-only replacement document in the overrides folder, reloaded live. |
| `.loomb` | The compiled, validated binary of a `.loom`; a build product of `LoomScreensPlugin`, never committed. |
| `Media("prefix:…")` | An element whose content is a native view or layer from a host factory (`chathistory:`, `lottie:`, `chatlist-activity:`). |
| Gate | A Release lab verdict (`gate: pass`) against the base or the legacy code. |
