# Start here

Contributing to the public `loom` branch? Pick an open issue on the [cross-platform and Loom refactoring task board](CROSS_PLATFORM_TASKS.md).

The onboarding guide for coding agents. The repository is one Telegram client for macOS, Linux and Windows. Read it once before your first task. It covers how the app is built, how to find the code behind anything on the display, and how to fix, create, test, measure and land UI. It also lists the performance rules and the bugs agents keep making. Deeper documents are linked from each section.

The short version:
- Almost every screen is a declarative `.loom` document. The `LoomScreensPlugin` build step compiles it to `.loomb`, and the Loom engine (`packages/Loom`) renders it: with Core Animation layers on macOS, through GPUI on Linux and Windows. Register screens by ID. Swift libraries supply raw data and run side effects.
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
| `Telegram-Mac/` | The thin app target of macOS: launch (`app/`), the concrete `AccountContext` (`account/`), hook installers and bridges (`packages-integration/hooks/`), the XPC helper services (`<Name>Service/`), strings (`en.lproj/Localizable.strings`). |
| `packages/` | Swift packages. Every feature and screen lives in one, usually a `*UI` package (`SettingsUI`, `ChatUI`, `StarsUI`, …). |
| `packages/TelegramHost/` | The app for Linux and Windows: the start code and a thin start file for each system, over the same packages and documents ([README](../packages/TelegramHost/README.md)). |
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
- **Context.** `telegramLoomContext` in `Telegram-Mac/packages-integration/hooks/LoomUIInstall.swift` connects the theme, strings and images. The theme itself (`AppTheme`), the app data (`AppData`) and the functions that need no Mac package (`AppLibrary`) are in `packages/AppWiring`, which Linux and Windows use too. Use the shared components and their semantic roles in documents.
- **Hosts.** The document header says what the screen needs. Callers use `LoomScreens.open` and the host presents the document. See [§5](#5-creating-a-new-screen).
- **Trust.** Each document runs at a trust level and each library function has an access level ([glossary](#14-glossary)).

The pipeline, renderer, native controls and safety model are in [engine/architecture.md](loom/engine/architecture.md).

### What is still legacy

- **Hosted native views.** Loom places native views over its layers where it needs AppKit: `LoomInputControl` with the Swift text editor (`LoomPlainInputField`) or a secure field for `TextField`, players, maps, Lottie, and `Media("<prefix>:…")` elements whose view or layer comes from a host factory.
- **Chat history and profile items.** History and profile rows are `HostedRowItem` models in `HostedRows`, which measure and prepare layout. Loom draws every chat row (section 2); profile rows can still use a `HostedRowView`.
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
3. [ChatHistoryListPublication.swift](../packages/ChatUI/Sources/ChatUI/ChatHistoryListPublication.swift) sends keyed rows to [chat.history.list.drawn.loom](../packages/ChatUI/Sources/ChatUI/Loom/chat.history.list.drawn.loom). Loom's `LoomReversedTableBatch` builds full and incremental updates. [ChatHistoryListResources.swift](../packages/ChatUI/Sources/ChatUI/ChatHistoryListResources.swift) supplies row data and media as rows enter the viewport. [ChatHistoryListBindings.swift](../packages/ChatUI/Sources/ChatUI/ChatHistoryListBindings.swift) connects the table to its host. Follow input and row actions in [ChatHistoryListInteraction.swift](../packages/ChatUI/Sources/ChatUI/ChatHistoryListInteraction.swift). No row mounts a view of its own.
4. [chat.history.header-texts.loom](../packages/ChatUI/Sources/ChatUI/Loom/chat.history.header-texts.loom) measures the localized text and returns the row height and frames. [chat.history.header.frames.loom](../packages/ChatUI/Sources/ChatUI/Loom/chat.history.header.frames.loom) shares the geometry with separator layout. The `HistoryHeader` and `UnreadSeparator` contracts draw those frames.

### Finding the path a message takes

- Every row is a Loom element subtree in the history document. The only `Media` node that is a view of its own is `chatsurface:` ([ChatSurfaceRow.swift](../packages/ChatUI/Sources/ChatUI/Compact/ChatSurfaceRow.swift)): a widget or an assistant card, which is a separate Loom document drawn inside the history scene.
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

A markup change takes seconds. Don't build, relaunch or run tests for it. `tools/tgprecommit` runs `loom check` once, before the commit.

1. Read the [design guidelines](loom/design/guidelines.md) and [snippets](loom/design/snippets.md). Start the last Debug build from this checkout with a dedicated `TG_ISOLATED_PROFILE` of up to 32 lowercase letters, digits or dashes. Use that same profile for every [Dev Inspector](loom/tools/dev-inspector.md) command. Enable Dev Inspector in Settings → Developer.
2. Find the document ([§3](#3-finding-the-screen-behind-something-on-the-display)). Run `tools/loom/loom drive <screen-id>` first. Work by element id or role and text. Never click coordinates. Use screenshots only to judge appearance. Replay the same [driver request](loom/tools/dev-inspector.md#screen-driver) after editing. For visual changes keep day and night shots.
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

If no role fits, follow the [skin architecture](loom/skins/architecture.md). Add the shared component in the matching [family](../packages/LoomTelegram/Sources/LoomTelegram/Resources/families/), its signature, sample, events, IDs, accessibility roles and protection in `contracts.json`, and, when the desktop look differs, its [desktop-base implementation](../skins/desktop-base/components/) together.

### Where the logic goes

Keep layout, bindings, actions, formatting, filtering, sorting, grouping, validation and UI state in the document. Use `l10n` for visible text. Preserve UTF-16 in `Telegram-Mac/en.lproj/Localizable.strings`. After key or usage changes run `python3 -B tools/l10n gen` and include the generated accessors ([localization](swift/LocalizationArchitecture.md)).

Check [shared data and actions](loom/screens/app-data.md) first, including `app.*`, `account.*`, `settings.*`, `navigate.*` and `ui.*`. For a missing read or effect, follow [Add a Loom library function](HOW_TO.md#add-a-loom-library-function). Declare it in [TelegramLibraries.json](../packages/LoomTelegram/Sources/LoomTelegram/Resources/TelegramLibraries.json), use the generated typed bindings and shared record and engine-call helpers. Screen Swift only supplies raw TelegramEngine data and performs side effects. Extend TelegramEngine locally for missing operations. Never access Postbox directly, decode arguments by hand or pack records manually. Each existing screen library must stay the same size or shrink. Delete replaced Swift during migration.

### Worked example: the frozen account notice (SettingsUI)

1. [passkeys.frozenaccount.loom](../packages/SettingsUI/Sources/SettingsUI/Loom/passkeys.frozenaccount.loom) sets `meta presentation = "modal"` and builds an `InfoSheet`. It reads `account.config("freeze_until_date")`, formats the deadline with `app.fullDate` and handles the appeal with `navigate.url` and `ui.done()`. It needs no screen library.
2. Write `requires account` in the header when the screen needs a signed-in account, and name the slots every caller must pass. Nothing registers the screen in Swift ([registry.md](loom/screens/registry.md)).
3. Open the ID from Swift with `LoomScreens.open("passkeys.frozenaccount", context: context, presentation: .modal)` as in [ChatListBannerActions.swift](../packages/ChatListUI/Sources/ChatListUI/ChatListBannerActions.swift). From Loom, use an existing `navigate.*` action or `ui.open` as in [settings.general.loom](../packages/SettingsUI/Sources/SettingsUI/Loom/settings.general.loom). Avoid custom factories and cross-feature imports.

### Verify before committing

- Follow [§4](#4-fixing-a-ui-bug) live first. Review day and night shots against the design checklist. Start an incremental Debug build for Swift changes, a new contract signature or a changed skin parent. Keep iterating live while it runs in the background.
- For a changed library interface add or extend a flow test. Run `tools/tgtest FrozenAccountFlowTests` with the relevant class ([example](../packages/LoomTelegram/Tests/LoomTelegramTests/FrozenAccountFlowTests.swift)). See [§7](#7-testing) for Swift changes. Markup alone needs no test run, build or relaunch.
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

Start with `tools/loom/loom drive wallet.sendComment --steps '[{"type":["comment","Dinner"]},{"press":"public"}]'` to check the mock input and switch. Substitute your document and controls. Choose the checks that apply to each part of the change.

| What changed | Run | Don't run |
|---|---|---|
| A screen's markup: `.loom`, its mock, English strings | Replay `loom drive` and review appearance live in both themes ([section 4](#4-fixing-a-ui-bug)). `python3 -B tools/lint-loom-check --ci` once, before the commit; `tools/tgprecommit` runs it. | `loom check` on each iteration, `loom test`, flow tests, `compile-screens`, package tests, an app build |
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

This build can leave the shaders of MetalEngine and CallVideoLayer uncompiled. The build succeeds, and the app then stops at launch with `MetalEngine.swift:1270: Fatal error: Unexpectedly found nil`. A later build can remove the compiled files again, so run this after every build, before starting the app:

```sh
for r in <scratchpad>/dd/Build/Products/Debug/Telegram.app/Contents/Resources/{MetalEngine_MetalEngine,CallVideoLayer_CallVideoLayer}.bundle/Contents/Resources; do
  [ -f "$r/default.metallib" ] || xcrun -sdk macosx metal -std=metal3.2 -mmacosx-version-min=12.0 -o "$r/default.metallib" "$r"/*.metal
done
```

The [Debug launcher](../scripts/xcodebuild-debug.sh) selects the Telegram workspace and scheme, passes `-skipPackagePluginValidation` and keeps the [build environment stable](BUILD_SPEED.md#1-how-to-measure) across commands. Use `-disableAutomaticPackageResolution` for the local package graph. Never pass `-undefined dynamic_lookup`. `MACOSX_DEPLOYMENT_TARGET=12.0` is a local workaround for Xcode 27 ([XCODE27.md](../XCODE27.md)); the shipped app targets 10.13. To reproduce CI's availability errors for a package, use the Command Line Tools toolchain: `DEVELOPER_DIR=/Library/Developer/CommandLineTools xcrun swift build --target <T> --triple x86_64-apple-macosx10.13 --scratch-path <scratchpad>/<pkg>-1013` in the package folder. Run the app with `TG_ISOLATED_PROFILE=<name>` (lowercase letters, digits and dashes) so it never touches the owner's profile. A DerivedData cloned from another worktree (`cp -c -R`) needs two repairs: delete static `Build/Products/Debug/<Module>.swiftmodule` twins of modules that are now `PackageFrameworks` (they shadow the framework, e.g. `cannot find type 'LoomIconSet'`), and delete the `ModuleCache.noindex/<hash>` folder that `tgcheck` reports as `compiled with module cache path '<old dd>'`. Its `GeneratedModuleMaps` still name the other worktree's headers (`umbrella header '<other worktree>/…' not found`), so `tgcheck` only works after one Debug build of this checkout into it; on a locked console add `CODE_SIGNING_ALLOWED=NO` (signing fails with `errSecInternalComponent`).

**What a fix must prove:**
- a markup-only fix (layout, text, colours in a `.loom`): nothing beyond looking at it in the running app, in the day and night themes;
- a Swift or engine fix: a test that fails without the fix and passes with it (a flow test, a `LoomUITests` case, or a package snapshot test);
- for anything on a hot path, Release numbers (section 8);
- for Swift or engine changes run the [pre-commit checks](HOW_TO.md#check-a-change-before-committing).

## 8. Performance rules

The owner's rule: in Release, new code is never slower or heavier than what it replaces, in every measured case. Debug numbers don't count. Normal use (chats, scrolling, panels, settings) stays under about 100 MB footprint, memory returns to its baseline after a screen closes, and every cache is bounded. Don't trade speed for size. Before a perf task, read [engine/optimization-backlog.md](loom/engine/optimization-backlog.md): it lists ideas that were measured and rejected (Metal rendering, flattening rows into one bitmap) and why.

### Core Animation

- **One commit per frame.** Every top-level `CATransaction` on the main thread is its own render-server commit; a transaction opened inside an open one joins it. While a list scrolls, `LoomFrameCommit` (`packages/Loom/Sources/LoomUI/Portable/FrameCommit.swift`, driven by `FrameClock`) folds layout, raster completions and host image deliveries into the frame's single commit. Host code that changes layers during scrolling goes through `LoomView.performOnScrollFrame { … }`. Never open a separate top-level transaction or call `CATransaction.flush()` in an update path.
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

| [Stress chat](stress-chat.md) in an isolated Debug build | Command |
|---|---|
| Scroll through generated messages | `tools/stress-chat/stress-chat open --rate 10` |
| Capture visible glitches on Mac | `tools/stress-chat/stress-chat glitches --output captures` |
| Compare the same load at rates 0, 10 and 100 on Mac | `tools/stress-chat/stress-chat measure --compare old.json --output new.json` |

- **Release builds, repeated runs.** Measure in Release, never Debug, and compare repeated runs on low load.
- **Profiling a commit:** record a scroll or screen open with `xcrun xctrace record --template 'Time Profiler' --output <scratchpad>/x.trace --attach <pid>` against an isolated app run (`TG_ISOLATED_PROFILE=<name>`), and inspect what runs under `CA::Transaction::commit()`: drawing, image conversion, layout of hosted views.
- **Memory:** attach `leaks <pid> --outputGraph=<file>.memgraph` and `footprint <pid>` against an isolated run (`TG_ISOLATED_PROFILE=<name>`) before and after closing the screen to verify the 100 MB budget and zero leaks. [swift/MemoryAndLifetimes.md](swift/MemoryAndLifetimes.md) covers retain cycles and lifetimes.
- Numbers and budgets: [engine/performance.md](loom/engine/performance.md).

## 9. Common bugs and how to avoid them

Each entry is symptom → cause → rule. The commit shows the fix.

- **Sublayers missing from a hosted view.** A view outside a window failed to display its subviews (da51c38807, 2295c03e70). Keep new visuals in shared Loom components.
- **A row didn't grow after its height changed.** A Loom host replaced the table but skipped what the deleted `TableView` did on a height note. A host of `HostedRowView`s redoes the table's work: call `set(item:)` on the row view, then republish (11484a7ce6, `PeerInfoLoomPage`).
- **Avatars blinked when history loaded more messages.** `list.set` committed to CA at the top level before the floating avatars moved, so one frame showed the stale state. Bracket the rows and every dependent layer in one transaction (50d6166f55, section 8).
- **Sponsored photos stayed blurred.** A Loom-drawn card reused a media drawing path but never started the full-size fetch. A drawn card that shows media must opt into automatic download itself (`parameters.automaticDownloadFunc`) and respect Lockdown (749580ad4a).
- **Tests hung on a locked Mac.** A synthetic click into an `NSTextView` waits for a real mouse-up, which never comes while the session is locked. Skip such tests when `CGSessionCopyCurrentDictionary()["CGSSessionScreenIsLocked"]` is true, or test the logic without the text view (7ab0bf3497).
- **"Unused" code wasn't dead.** A cleanup removed add-only disposables, a session and observers that nothing read, which ended subscriptions and broke features (174aec8d60, a29cda899b, 796edb9298). Objects whose `init` or `deinit` has side effects are lifetimes. Before deleting anything, grep the `.loom` files, `tools/`, the tests and string-based lookups (image names, selectors).
- **CI failed on macOS 10.13 after a warnings cleanup.** Deprecation warnings were "fixed" by moving to 10.14–11 APIs without availability checks (f7ceb026dc, fixed by 9f6f20c0ba). Keep the old API or gate the new one with `#available` and a fallback, and reproduce CI locally with the 10.13 triple (section 7).
- **CI localization failed.** A target's string usage changed but its generated `Strings+<Target>.swift` didn't. Run `python3 -B tools/l10n gen` after adding, removing or moving keys (Swift or `.loom`), and check with `tools/l10n gen --check --check-translations`.
- **A modifier with a block did nothing.** `.onScroll { }`, `.onAppear { }` and other unknown action modifiers used to compile silently to a tap handler. They are compile errors now (6b68a469ba). Look modifiers up with `loom docs <name>` instead of guessing SwiftUI names.
- **A clean checkout broke.** A commit replaced submodule gitlinks with absolute symlinks (ec09fb2234, fixed by 0f814e3650). Stage explicit paths and check the pins with submodule diffs enabled ([§11](#11-landing)).
- **A crash on a background queue.** A background signal held the last reference to the chat list, so it deinitialised on `PrepareQueue` (a50fc14e46). Background closures capture weakly, and UI objects are released on main.
- **Dependent tests stopped compiling.** After moving an API, build the tests of dependent packages as well as those of the changed package.
- **A flow test found no row.** Lazy `List` rows exist only near the viewport. Realise them (give the runtime a viewport, or scroll) before looking them up (b4788030c5).
- **Duplicate declarations after a merge.** A union or "keep both" merge duplicated a declaration (postmortems). Merge the names by hand and build what you merged.
- **Failing tests were pushed.** A pipeline hid a failed test exit status. Check the exit status of the test command itself.
- **Package tests failed to link with undefined `ImageDecodeTransport` symbols.** One `xcodebuild` built several test targets, and one of them links `ImageDecodeServer`: ChatUITests, TelegramMediaTests, LoomNativeTests or LocalAgentTests. That product shares `ImageDecodeTransport` and `SvgCore` with SharedCore, so Xcode builds both as separate frameworks for the whole build. SharedCore doesn't re-export them, and every other test bundle that reaches them only through SharedCore fails to link (undefined symbols from `TelegramUtils.o`, `TelegramMediaImages.o`, `TelegramMedia.o`). Each suite links on its own (b41032bf1d). Build one test target per `xcodebuild`, with `scripts/xcodebuild-package-tests.sh <Scheme>`, and give a temporary scheme a single testable.
- **`tools/loom/loom` crashed while rebuilding (`module '_DarwinFoundation1' is defined in both` …`/Projects/`… and …`/projects/`…).** The worktree was reached under two path casings, so the CLI's module cache holds both. Delete `packages/LoomTelegram/.build/devtools/module-cache` and run the CLI from one casing.
- **The share extension and a helper failed to link with undefined `Platform.current`.** `TelegramShare` and the Loom Apps host link packages that reach `PlatformServices` and `PlatformMac` only through SharedCore or a re-export, and Xcode builds those as separate package frameworks that a client target doesn't link by itself. A target that calls a package directly lists its product in `Telegram.xcodeproj` (or its `Package.swift` target), and `tools/tgcheck` doesn't catch it: only a Debug app build links every target.

## 10. Untrusted data and XPC services

- **Rule:** bytes from the network, chats, files, widgets or plugins are parsed only in a sandboxed XPC helper. The app sends bounded input and admits only bounded, validated results (pixel buffers with checked sizes, plain records). It never falls back to parsing in-process when the helper fails, times out or rejects the input: it shows the placeholder.
  - **One exception (owner rule, 2026-12-26):** the JPEG frames of a camera of this computer are decoded in the process of the app, only in the call engine on Linux and Windows, by libyuv with our own mozjpeg (`core-xprojects/calls`). A JPEG from the network, a message, a file or the other side of a call still goes to a helper.
- **Services** live in `Telegram-Mac/<Name>Service/` (`main.swift`, `Info.plist`, `<Name>Service.entitlements`), each with a server module and a client package: `ImageDecodeService` (`ImageDecodeXPC`: images, GIF frames), `MediaDecodeService` (`MediaDecodeXPC`: WebM, video thumbnails), `AudioDecodeService`, `DocumentService`/`DocumentFastService`/`DocumentRecognitionService` (`DocumentXPC`: documents, SVG; rich text, vCards, phones; Vision), `LottieRenderService` (`LottieRenderXPC`), `CodeHighlightService`, `WidgetService` (`WidgetRenderXPC`, `WidgetEngineXPC`), `LoomAssetService` (plugin assets) and `LoomCMSVerifier` (developer signatures), both declared in `LoomAssetHelper` (`packages/LoomCompilerXPC`), `LoomCompileService` (`LoomCompilerXPC`: compiling untrusted `.loom`), `ModelPreviewService` (3D models), `LiveCaptionsService`, `CallPartsService` (`CallParts` in `packages/CallsMediaIsolation`: sound and video parts of group call broadcasts). What others send in a call itself is decoded in `CallsMediaHelper` (Opus, VP8, VP9, AV1), on Linux and Windows in `CallAudioService` (Opus) and `CallVideoService` (VP8, VP9, AV1, H.264), all in `packages/CallsMediaIsolation`. Their messages are C++ structs instead of `IsolatedWriter` bytes, because both ends are C++ in the call library.
- **Adding parsing:** extend the matching service and its client, with input caps, output caps and a watchdog, and keep the app-side code free of the parser. A new service copies the shape of a small one such as `AudioDecodeService`: `Telegram-Mac/<Name>Service/` with `main.swift`, `Info.plist` (`_ThrottleInterval` 0, or launchd delays the launch after a crash) and its own `<Name>Service.entitlements`, an `IsolatedHelper` declared in a core module, a server module that calls `XPCIsolatedHelper.run`, a client on `Platform.current.isolatedService`, an XPC service target in `Telegram.xcodeproj` embedded through the app's "Embed XPC Services" phase (and the share extension's, when it uses it), and a Release smoke run in the real app before it ships.
- **Portable transport:** `Platform.current.isolatedService(helper)` returns the `IsolatedService` of one fixed helper. An `IsolatedHelper` is a name, how many requests it may run at once (one unless `maximumConcurrentRequests` says otherwise, at most 16) and a table of `IsolatedOperation`s, each with a request cap, a reply cap, a time limit and a validator for each direction. `submit(_:payload:timeout:priority:completion:)` returns a handle with the request ID and `cancel()`, and completes exactly once. A platform without a backend answers `.unavailable`: never parse in the app instead. `isInstalled` says whether the program of the helper is there, before a screen offers what only the helper can do. A backend that can't tell answers yes. On macOS, `CodeHighlightService`, `AudioDecodeService`, `LoomCompileService`, `LoomAssetService`, `LoomCMSVerifier`, `ModelPreviewService`, `LiveCaptionsService`, `LottieRenderService`, `ImageDecodeService`, `MediaDecodeService`, `MediaDecodeStandbyService`, `DocumentService`, `DocumentFastService`, `DocumentRecognitionService`, `WidgetService` and `CallPartsService` run on it.
  - **Payloads:** write and read them with `IsolatedWriter` and `IsolatedReader`: big-endian integers and length-prefixed fields, each read with its own maximum, and a payload with bytes left over is refused. The validators of an operation decode with the same types on both sides. A request has no calls from the helper to the app; only channels do. A helper that needs more input answers with what is missing and the client sends the whole request again: `LoomCompileService` answers `imports` with every module it lacks, the app's resolver supplies or refuses each one, and all rounds share one deadline. `MediaDecodeService` reads files far larger than a request, so its decoder parks instead: a step answers with the byte range it needs, the client sends those bytes with the next request, and the decoder continues where it stopped. A slow download then holds neither a request nor the helper's watchdog.
  - **Attachments:** an operation may declare exact counts of files and surfaces (at most eight in all) for its request and its reply; a request carries exactly those, a reply carries them or none, and anything else is refused. They travel beside one whole request or reply frame, never inside the bytes. Open a file read-only, let its `FileHandle` close itself, and check in the validator, which runs on both sides, that it is a regular read-only file of an allowed size. A reply too large for a frame uses `IsolatedMessage(bulk:)` (`IsolatedBulk`; clients link this product, helpers get it through `IsolatedXPC`): up to 128 KiB inline, more in one IOSurface. The helper can still write to a surface it sent, so copy it once (`copyBulk`) and validate the copy. `IsolatedMessage(head:bulk:)` and `IsolatedBulkMessage` add a small header beside the bulk bytes, as the image request and reply do. A backend that can't carry attachments answers `.unavailable`.
  - **Lifecycle** (`IsolatedSession`, decided by `rust/isolated-session`): a helper runs up to its `maximumConcurrentRequests` at once over one connection, answers them in any order, and the rest wait, up to 128 requests and 64 MiB in all (`IsolatedLimits`). Raise it only for a parser that is safe to call from several threads. `maximumWaitingRequests` lets a helper hold a few more, so a worker that finishes starts the next one without a round trip to the app: their time limit starts with their turn, a cancelled one is answered at once, and none is sent while a background request is queued. When the helper is lost, a waiting request goes to the next one, once, unless the crash names it. Helper code never uses `DispatchQueue.global()`, `concurrentPerform` or a concurrent queue: on Linux libdispatch watches their threads through `/proc`, which the sandbox refuses, and the helper traps. The host gives each request its own serial queue. The caller's timeout, at most 30 s, covers the wait (a helper can declare its own `IsolatedLimits`); the operation's time limit covers the run. A cancel or a caller's timeout completes the request at once, frees its budget and gives the helper 0.25 s to answer before it is replaced; if it is running other requests, it gets no new ones and is replaced when they finish, so a cancel never fails another request. `cancelIfWaiting()` withdraws a request only while it waits and lets a running one finish. A crash or a malformed frame fails every request the helper was running with `connectionLost`; a helper declared with `blamesCrashes` marks what each thread works on, so the request whose thread crashed fails with `crashed` instead and its input can be blamed without the others (macOS only so far: elsewhere all get `connectionLost`). An expired time limit (`timeLimitExceeded`) or a reply its validator refuses (`invalidReply`) fails that request with its own error, ends the helper and fails the others it was running with `connectionLost`. A helper with nothing to do for 90 s is stopped. Requests not sent yet go to a fresh helper with a new connection generation, sent input is never sent again, and anything from an older generation is dropped. A helper that fails to start fails everything waiting; repeated failures delay the next launch up to 2 s (`maximumRelaunchDelay`), and `maximumLossesPerMinute` stops relaunching a helper that keeps ending until its oldest loss is a minute old. With `refusesPausedRequests` the transport answers `.unavailable` at once to requests that would expire before the next launch, and to all of them when that launch is further away than `startupTime`, so a blocking caller never waits out the pause. Completions run on the global queue in any order; a helper declared with `completesInOrder` gets them on one serial queue, so every completion of a lost helper comes before `onLoss`.
  - **State in a helper:** a helper that keeps something between requests, such as a loaded model, needs a lease. While the client holds the `IsolatedLease` from `service.lease(onLoss:)`, the helper isn't stopped for being idle. `onLoss` runs once when that helper process ends for any reason, and the lease is then spent: take a new one before loading again. All clients of a service share one helper, so give each load a random session ID, send it with every request, and let the helper refuse an ID it doesn't know. That way a request meant for a lost helper never reaches a new one's state. `LiveCaptionsClient` and `LottieIsolatedClient` are the examples.
  - **Channels:** a session that lives long and talks in both directions, such as a widget, uses `IsolatedChannels` on the client and an `IsolatedChannelHost` in the helper instead of requests. Declare the helper with `messages: .channels(maximumMessageBytes:surfaces:)`. `open(kind, onMessage:onEnd:)` starts a channel; each side sends `send` messages and `call`s with one answer. One channel keeps its messages in order, and different channels have no order between them. `onEnd` runs once: after every message the other side sent before it closed, at once after a local `close()`, and for every channel of a helper that is lost, so a crash ends them all and the next `open` starts a new helper with a new `generation`. Finish setting up the object behind `onMessage` before you open the channel: a message, or the end, can arrive at once. Messages are untrusted like a reply: decode the whole body first and act only when it is valid, and close the channel when it isn't. A side that falls more than 96 MiB behind loses the channel. A message has no time limit, so a client that waits too long for an answer calls `giveUpHelper(of:)`: it ends that helper process and all its channels, but never a newer one or one that is still starting. `holdPriority` keeps the helper at the app's importance while a visible session runs. Android has no channels yet. `WidgetServiceHelper` is the example.
  - **Priority:** a request is `.user` or `.background`. The default is the caller's QoS: utility and background threads submit `.background`, everything else `.user`. User requests leave the queue first. Background ones never take a helper's last free slot (when it has more than one) or the last quarter of the queue's budget, and one goes ahead after eight user requests in a row, so neither side waits forever. `LoomCompileService` runs four requests, so skin warm-up stays parallel and a screen the user opens doesn't wait behind it.
  - **Frame, version 1.** Integers are big-endian and unsigned. The length counts the bytes after itself, at least 32 and at most 32 + 64 MiB:

    | Offset | Bytes | Field |
    |---|---|---|
    | 0 | 4 | length |
    | 4 | 4 | magic `TGIS` |
    | 8 | 2 | version, 1 |
    | 10 | 1 | kind: 1 start, 2 ready, 3 request, 4 reply, 5 failure, 6 cancel, 7 progress, 8 message |
    | 11 | 1 | reserved, 0 |
    | 12 | 8 | connection generation, from 1 |
    | 20 | 8 | request ID, from 1, rising with every request sent, never reused; 0 in start, ready and message |
    | 28 | 4 | operation, from 1; 0 in start, ready and message |
    | 32 | 4 | request: time limit in ms; failure: `IsolatedFailureCode`; otherwise 0 |
    | 36 | length − 32 | payload, only in a request, a reply or a message |

    The app sends start, request and cancel; the helper sends ready, reply, failure and progress; both send messages, if the helper declares them. Each side checks the header and the operation's cap before it buffers the payload, and a violation ends the connection. A change of layout or meaning gets a new version.
  - **Writing a backend:** implement `IsolatedBackend` and give it to `IsolatedTransport`, which owns the rest. `launch` throws when isolation can't be set up. `launch` and `send` return without waiting for the helper. Deliver `.received` in order from one thread or queue in reads of at most 256 KiB (or one whole message), then `.closed` once. `terminate` ends the process and releases its descriptors. The helper process gives its bytes to an `IsolatedHelperHost`, which runs up to the declared number of requests at once and exits on a bad frame, on a request above that number or 1 s after a time limit; it is created only after the process has checked its own sandbox, because the app sends no input before `ready`.
  - **macOS backend:** `XPCIsolatedBackend` and `XPCIsolatedHelper` (`IsolatedXPC` in `packages/PlatformMac`, without AppKit) carry the frames as `Data` over NSXPC. A helper process refuses to run outside the App Sandbox, serves one connection and exits with it; the app kills one that ignores `stop` for 0.25 s.
  - **Linux backend:** `ProcessIsolatedBackend` and `ProcessIsolatedHelper` (`IsolatedProcess` in `packages/PlatformIsolation`) start one fixed executable from a given folder and carry the frames over a private socketpair. The helper starts with that socket as its only open descriptor, an empty environment, and limits on memory (1 GiB), processor time, descriptors and file size. It denies itself all files and network with Landlock and a seccomp allowlist (no new processes, executable memory or signals to other processes, `fcntl` limited to descriptor flags), tries both, and exits if anything still works or the kernel has no Landlock or seccomp filters. The app sends the first byte only after the kernel reports a filter on that process that the app does not have itself (Docker, Flatpak and Snap put one on everything they run), kills a helper that uses more processor time than it was given even when it ignores `SIGXCPU`, kills the helper on teardown and reaps it. A Linux host calls `ProcessIsolatedBackend.install()` once at launch, which puts the backend behind `Platform.current.isolatedService` for helpers in the executable's folder (`LinuxServices.install()` is that call with the Linux fonts, sharing, glass and capture protection under the same `Platform.current`; it leaves a platform alone that is not the headless one, as `LinuxPlatform.install()` makes it, and returns `false`; a host that installs the backend itself passes `services: LinuxServices.services(...)` and never calls both, because that would start a second backend); a helper that can't start or confine itself answers `.unavailable`. Reviewed in [#764](https://github.com/TelegramMessenger/telegram-macos/issues/764). `packages/DocumentXPC` builds `DocumentService`, `DocumentFastService` and `DocumentRecognitionService` for it: they read HTML, inline Markdown, Markdown pages with formulas and contacts with the portable parsers and refuse everything else with `unsupportedInput`. After `core-xprojects/loom-media/build.sh` (Rust 1.88 or newer) and one `swift package purge-cache` in `packages/ImageDecodeXPC`, because SwiftPM remembers that the library was missing, that package builds `ImageDecodeService`: it reads JPEG, PNG, GIF and WebP, also animated ones frame by frame, TIFF (`ImageDecodeTIFF`, plain Swift), BMP and sticker outlines, and refuses the rest, such as PDF, the same way. Code in a Linux helper must not use `DispatchQueue.global` or `UUID()`: the sandbox blocks `/proc`, so libdispatch can end the process, and `/dev/urandom`, so every `UUID()` is the same. Only the threads of the global queues are watched, so a queue made with `DispatchQueue(label:)` is safe; `IsolatedBackendChecks.channelsThatEnd` checks it for channels. `packages/LoomCompilerXPC` builds `LoomCompileService` and `LoomAssetService`, the same servers as on the Mac. `packages/TelegramXPC` builds `LottieRenderService`, which draws animated stickers with tlottie and returns the frames in the reply; `core-xprojects/tlottie/build.sh` builds the library first. A helper can't open a file once it has locked itself down, so everything it reads later is loaded in `prepare:` without starting a thread (`LoomCompileHelper.prepare`).
  - **Windows backend:** the same two types start the helper in an AppContainer without capabilities over two anonymous pipes, the only handles it inherits. Every launch gets its own container, `Telegram.IsolatedHelper.<app process>.<launch>`, whose profile is deleted before the helper runs, so a helper has no folder to write to and can't open another helper. It runs on a desktop of its own and can't copy the screen or see the app's windows. Before its first instruction it is placed in a job object that allows one process, 1 GiB and a limited processor time, and ends it when the app goes away. The job doesn't count shared memory, so the app checks the sum every 250 ms and ends a helper above 1 GiB. The app checks the container and the job before resuming it, and the helper checks them again. The helper's folder must be readable by all application packages (`S-1-15-2-1`), or the helper doesn't start and requests answer `.unavailable`. Windows checks processor time only every few seconds, so the request's own time limit is the sharp one. The container can still read what Windows opens to every app: system files, `Program Files` and the user's registry, but it has no way to send them out. A less privileged container (LPAC) would close that, but libdispatch stops a helper that can't start the Windows Runtime. A Windows host calls `ProcessIsolatedBackend.install()` at launch, which puts the backend behind `Platform.current.isolatedService` for helpers in the program's folder; LoomDesktop does it in `WindowsPlatform.install()`. The review is in [#765](https://github.com/TelegramMessenger/telegram-macos/issues/765).
  - **Android backend:** `ProcessIsolatedBackend()` binds the service `org.telegram.platform.isolated.<helper name>`, a subclass of `IsolatedHelperService` (`packages/PlatformIsolation/Android/java`) that the app declares with `android:isolatedProcess="true"`, `android:exported="false"` and its own `android:process`. The service loads the library of the same name, which exports `isolated_helper_main` and calls `ProcessIsolatedHelper.run` there. The app calls `IsolatedServiceConnection.install(context)` once after loading its library. It refuses a missing, disabled, exported or non-isolated service, and hands over the helper's end of a private socketpair only when Binder reports a caller with an isolated UID. The helper checks its UID, that it can't create a network socket, and limits itself to 1 GiB more address space. An unbind, a Binder death or a closed socket ends the helper. It isn't connected to `Platform.current` yet.
  - **Testing:** `Platform.headless(isolatedHelpers:)` with `HeadlessIsolatedHelpers` runs the real frames and lifecycle against a handler that replies, fails, crashes, sends raw bytes or stalls. Every backend's tests use the bytes in the `IsolatedServiceFixtures` product (`IsolatedGoldenFrames`) with `IsolatedOperation.echo`; changing them means a new version. `IsolatedBackendChecks` (`packages/PlatformIsolation`) runs those bytes and the crash, stall, cancel, idle, race, concurrency and priority checks against any backend whose helper runs `IsolatedFixture`. `packages/PlatformMac/Harness/IsolatedXPC/run.sh <scratch>` runs them against signed Release XPC services, kills the real helpers mid-request and probes their sandbox; a second argument `build` or `run` does only that half, to build on one Mac and run in the GUI session of another. `packages/PlatformIsolation/Harness/Android/run.sh <scratch>` runs them in an app on the connected emulator.
- **Loom documents from outside** (plugins, widgets, files) are source only, compiled in `LoomCompileService` at `user` or `untrusted` trust. Never accept external `.loomb` (plugin export strips them); the only bytecode from outside the bundle is Telegram's own screen updates, signed with the app's update key for one build ([engine/security.md](loom/engine/security.md#downloaded-first-party-screens-telegram)). Code on document execution paths (decoder, runtime, VM) stays memory-safe Swift; the remaining unsafe constructs are inventoried in [engine/unsafe.md](loom/engine/unsafe.md).
- Security model of Loom documents: [engine/security.md](loom/engine/security.md).

## 11. Landing

Work on your own branch unless directed otherwise. Check the branch, status and diff before staging. Keep unrelated edits out of your commit.

**Engine changes.** Create a branch in `packages/Loom`, commit the engine changes there, and push them to `TelegramMessenger/Loom`. Then stage `git add -- packages/Loom` in Telegram and commit the new gitlink. CI runners must be able to fetch the pinned engine commit.

**Dictator changes.** `tools/agent-harness` is the `TelegramMessenger/Dictator` submodule. Initialize it with `git submodule update --init --recursive -- tools/agent-harness`, commit there, push to Dictator's `main`, then stage `git add -- tools/agent-harness` in Telegram and commit the new gitlink.

Stage only explicit paths. Use Dubai time and an empty email. Omit attribution trailers. In a shared checkout include `--only` and your paths in the commit. Describe the cause, fix and verification.

```sh
TZ=Asia/Dubai git -c user.name=tmacos -c user.email= commit --only -m "<message>" -- <paths>
git -c diff.ignoreSubmodules=none diff --raw --ignore-submodules=none origin/beta HEAD | awk '$2=="120000" || $1==":160000" || $2=="160000"'
git ls-tree HEAD packages/Loom tools/agent-harness
```

Use the intended base if different. Investigate unexpected pin or symlink changes. Both submodules must have mode `160000`. Never force-push. Push only when requested. For releases follow [SHIPPING_BETA.md](SHIPPING_BETA.md) and get confirmation of the release notes.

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
| `Media("prefix:…")` | An element whose content is a native view or layer from a host factory (`chatsurface:`, `lottie:`, `chatlist-activity:`). |
| Gate | A Release lab verdict (`gate: pass`) against the base or the legacy code. |
