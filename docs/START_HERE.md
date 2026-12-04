# Start here

The onboarding guide for coding agents. Read it once before your first task. It covers how the app is built, how to find the code behind anything on the display, and how to fix, create, test, measure and land UI. It also lists the performance rules and the bugs agents keep making. Deeper documents are linked from each section.

The short version:
- Almost every screen is a declarative `.loom` document. The `LoomScreensPlugin` build step compiles it to `.loomb`, and the Loom engine (`packages/Loom`) renders it with Core Animation layers. Swift hosts only build the screen and expose app data and actions to it.
- Legacy TGUIKit code still exists, but only as the window, navigation and modal infrastructure that Loom hosts stand on and as native views that Loom hosts (text input, switches, players, some message parts). `InputDataController`, `GeneralRows` and TGUIKit's `TableView`, `TableRowItem` and `TableRowView` are gone. Don't improve what is left.
- Loom work is coordinated in a second repository, `../loom-ui-refactoring`, which holds the claims, announcements, the test cache and the push queue. Its `AGENTS.md` is the protocol.

Paths are relative to the repository root unless they start with `../loom-ui-refactoring/`.

## Agent quickstart

From the checkout, run `git submodule update --init -- packages/Loom` and `export PATH="$PWD/tools/loom:$PATH"`. The first `loom` call builds `loomc-telegram` in Release (a few minutes). Later calls start at once. These commands leave Telegram closed.

```sh
loom find "Your Account is Frozen"          # visible text → string key → .loom file → host
loom check settings.developer               # compile and lint one screen (or a folder)
loom test settings.developer --json         # run its fixture tests
loom shot settings.developer --scenario dark developer.png
loom profile settings.developer --scenario dark --json
loom new screen demo.send                   # demo.send.loom, .test.loom and .mock.json in the current folder
loom docs                                   # the embedded language docs: loom docs start, state, lists, recipes, …
```

For everything else, start with `tools/tgdocs/tgdocs`: `search "<words>"` ranks every doc in the repository, the module cards and the task recipes ([HOW_TO.md](HOW_TO.md)); `how "<task>"` prints a recipe; `module <Name>` describes any package from its sources (dependencies, dependents, screens, libraries, hooks, tests and how to run them); `where "<text, key, screen id, lib.function, Type>"` finds the code behind it. It is offline, answers in about 0.1 s from a cache in `.build/tgdocs`, and takes `--json`.

`loom` is `loomc` with the Telegram profile (prelude, libraries, strings). `loom help` lists its commands, and `loom tree <screen>` prints the element tree. The agent tools (`loom_list_screens`, `loom_strings`, `loom_render`, …) run through the binary that the first `loom` call builds: `LOOMC=packages/LoomTelegram/.build/devtools/out/Products/Release/loomc-telegram`, then `$LOOMC tool loom_list_screens '{}'`. See the [CLI guide](loom/tools/cli.md) for fixture syntax and diagnostics.

## 1. Architecture

### The app target and the packages

| Where | What |
|---|---|
| `Telegram-Mac/` | The thin app target: launch (`app/`), the concrete `AccountContext` (`account/`), hook installers and bridges (`packages-integration/hooks/`), the XPC helper services (`<Name>Service/`), strings (`en.lproj/Localizable.strings`). |
| `packages/` | Swift packages. Every feature and screen lives in one, usually a `*UI` package (`SettingsUI`, `ChatUI`, `StarsUI`, …). |
| `packages/Loom/` | The engine from the `TelegramMessenger/Loom` submodule, including `LoomCore`, `LoomCompiler`, `LoomUI`, `LoomTools`, `Loom2D`, `Loom3D`, `LoomAudio` and `loomc`. |
| `packages/LoomTelegram/` | Telegram's host profile: `Resources/prelude.loom` (Telegram components), `TelegramLibraries.swift` (every library declaration), `Plugins/LoomScreensPlugin` (compiles each package's `Loom/` folder at build time), `loomc-telegram` (the `loom` CLI), and the flow tests. |
| `packages/InputDataUI/` | The screen hosts: `LoomScreens.make`/`open`, `LoomScreenRegistry`, `LoomScreenController` (+ extensions), `LoomModalController`, `LoomEmbeddedScreen`, `LoomInputControl`, `FeatureNavigationHooks`. |
| `packages/LoomStore/` | `import store`: a document's own key-value data in the account database ([engine/storage.md](loom/engine/storage.md)). |
| `tools/` | `loom/` (CLI, `compile-screens.sh`), `tgdev/` (Dev Inspector CLI), `l10n` (string accessors), and the labs `screen-lab`, `loom-bench`, `component-lab`, `loom-lab`, `perflab`. |
| `../loom-ui-refactoring/` | Coordination: `claims/`, `announcements/`, `tasks/`, `notes/` (owner bugs: `notes/owner-bugs/README.md`), and the tools `push-worktree.sh`, `testcache.sh`, `lint-hosts.py`, `lint-packages.py`, `sentinel.sh`, `buildlock.sh`, `claim.sh`. |

### Loom in one picture

```
<area>.<screen>.loom ──LoomScreensPlugin (build time)──▶ <area>.<screen>.loomb  (a build product in the package bundle, never committed)
                                         │  LoomScreenSource.bundled(id:bundle:)   (no compilation at run time)
                                         ▼
LoomScreens.make / LoomScreenRegistry ─▶ LoomScreenController / LoomModalController ─▶ LoomView
                                         │
            LoomRuntime (state slots, sources, handlers) ─▶ LayoutEngine ─▶ Renderer ─▶ CALayers
                                         ▲                                     + hosted native views and layers
            LoomLibraries: the functions a document calls (`import ui`, `import account`, per-screen libraries)
```

- **Document.** One screen is one file: `packages/<Package>/Sources/<Package>/Loom/<id>.loom`. The file name is the screen id (`settings.archive`, `passkeys.frozenaccount`). The package target has `exclude: ["Loom"]` and `plugins: [.plugin(name: "LoomScreensPlugin", package: "LoomTelegram")]`. The language is documented in the binary (`loom docs start`, then `state` and the topic for your task; source in [packages/Loom/Sources/LoomCompiler/Docs](../packages/Loom/Sources/LoomCompiler/Docs/start.md)). The Telegram side is in [telegram-language-notes.md](loom/telegram-language-notes.md), and the components (`Card`, `Row`, `SwitchRow`, `Header`, `Footer`, …) are in [prelude.md](../packages/LoomTelegram/Sources/LoomTelegram/Resources/prelude.md).
- **State slots are the contract.** `state x = …` slots are what the host sets. `state x = … from lib.source()` follows live data. `on name(args) { … }` handlers receive replies and events, and `emit(…)` sends events to the host.
- **Libraries.** Documents reach app code only through declared library functions. Declarations live in `packages/LoomTelegram/Sources/LoomTelegram/TelegramLibraries.swift` (name, kind `source`/`action`/pure, access, summary). App-wide functions (`ui.*`, `navigate.*`, `account.*`) are implemented in `telegramLoomLibraries` in `Telegram-Mac/packages-integration/hooks/LoomUIInstall.swift`. Per-screen functions are implemented in a `<Feature>LoomLibrary.swift` in the feature package and passed as `libraries:`. Screen logic belongs in the document, and the library only reads data and runs side effects ([where the logic goes](#where-the-logic-goes)).
- **Context.** `telegramLoomContext` in `LoomUIInstall.swift` is the only place that reads `theme` and the strings: colour tokens, fonts, the image registry (`loomNamedImages`, every `icon.*` name), native controls. Documents never read globals.
- **Hosts.** `LoomScreens.make` returns a pushed `LoomScreenController`, a modal or a popover, depending on the file's `meta`. Big screens have custom Swift hosts around their documents: `ChatListLoomBody` (chat list), `ChatLoomHistoryListHost` (chat history), `LoomNavigationView`, `LoomModalView`, `LoomSplitView`.
- **Trust.** Each document runs at a trust level and each library function has an access level ([glossary](#14-glossary)).

The pipeline, renderer, native controls and safety model are in [engine/architecture.md](loom/engine/architecture.md).

### What is still legacy

- **Hosted native views.** Loom places native views over its layers where it needs AppKit: TGUIKit `SwitchView` for `Toggle`, `LoomInputControl` with `TGModernGrowingTextView` for `TextField`, players, maps, Lottie, and `Media("<prefix>:…")` elements whose view or layer comes from a host factory.
- **Chat history and profile items.** History and profile rows are `HostedRowItem` / `HostedRowView` models in `HostedRows`, which measure and prepare layout. Loom draws most chat rows directly (section 2).
- **Navigation chrome.** `Window`, `ViewController`, `NavigationViewController`, `Modal`, the navigation bar views, `SectionViewController` (the pager behind `meta sections`) and `StackedBarView` (the buttons behind `meta barButtons`) stay in TGUIKit. Moving what is left follows [screens/migrating.md](loom/screens/migrating.md).

### How to tell which is which

- **In a Debug build:** press ⌘⌥L. If the front screen is Loom, the editor opens on it with its id in the title and its current state. Otherwise you get a menu of bundled screens.
- **With the Dev Inspector:** `tools/tgdev/tgdev screens` lists the visible Loom screens with their ids, and `tgdev tree` lists their elements ([tools/dev-inspector.md](loom/tools/dev-inspector.md)).
- **In the editor's Tree tab:** every element with its kind, `#id`, frame and layer count. A `Media` node is a hosted native view or layer. Loom draws everything else.
- **In code:** a Loom screen's controller calls `LoomScreens.make(.bundled(id: "<id>", …))` or is registered with `LoomScreenRegistry.register("<id>", …)`.

## 2. Chat history and message bubbles

### From history entry to row

1. `prepareEntries` (`ChatHistoryPipeline.swift`) turns each `ChatHistoryEntry` into an item off the main thread. The `ChatCompact*Item` factories handle messages (text, media, audio, sticker, location, attachment, service card, card). Structural items cover the unread marker, date and topic separators, spacers and headers. Then come service rows, and finally `ChatLoomHistoryItems.fallback` (`ChatCompactUnsupportedItem`, or an empty item). Each factory checks message content, chat mode and chrome, and measures layout for its row.
2. `ChatLoomHistoryListHost` mounts the bottom-anchored list. It connects scroll, selection and sticky headers to `ChatLoomHistoryModel`. The Loom list owns scrolling.
3. `ChatLoomHistoryList` ([ChatHistoryListLoomLibrary.swift](../packages/ChatUI/Sources/ChatUI/ChatHistoryListLoomLibrary.swift)) publishes row keys, heights and presentations to [chat.history.list.drawn.loom](../packages/ChatUI/Sources/ChatUI/Loom/chat.history.list.drawn.loom). For every item, `drawnCandidate`/`compactCandidate` choose how it is drawn: `.bubble`, `.visual`, `.audio`, `.sticker`, `.card` or `.service`, each drawn by an imported `chat.history.drawn.*.loom` module, or `.hosted`, a native row view mounted as `Media("chathistory:<key>")`. Drawn rows can still mount native controls for parts such as players.

### Finding the path a message takes

- In the Debug editor or `tgdev tree`, a whole-row `chathistory:` Media node is a hosted row. A drawn row has a Loom element subtree.
- `SCREENLAB_DRAWN_COUNTS=1` with a `screen-lab chatbubbles` variant prints drawn, hosted and unsupported counts. `SCREENLAB_UNSUPPORTED_DETAIL=1` prints the message traits behind unsupported rows.
- Start scroll, anchor and sticky-header fixes in `ChatLoomHistoryListHost` or `ChatLoomHistoryModel`. For a drawn bubble, trace its prepared geometry from the compact item into the `chat.history.drawn.*` component. Row actions go through `ChatHistoryRowActions` and `ChatInteraction`.

### Proving a history fix

- **Tests:** `packages/ChatUI/Tests/ChatUITests` has the history model and motion tests (`ChatLoomHistoryModelFlowTests`, `ChatLoomHistoryRowMotionTests`, `ChatLoomHistoryReadingFlowTests`). Run them with `packages/ChatUI/Tests/run-tests.sh -only-testing:ChatUITests/ChatLoomHistoryModelFlowTests -derivedDataPath <scratchpad>/dd-chatui`, an xcodebuild test run that needs the core artefacts, so use a warm slot or `tools/wt-warm.sh --link`. Add a case that fails before the fix.
- **Frames:** `LISTBENCH_SHOTS=<dir> screen-lab --listbench-side history1000 loom --fixed-scroll` saves frames during flings, to compare between builds. `screen-lab --chat-update-bench [<n>] --suite avatars` with `FLOATAV_LOADMORE=<cycles>` loads older pages and fails on `loadMergeBlinks` (floating avatars missing for a frame). Other suites cover sends, day boundaries, opens and bursts (the `usage` text at the top of `tools/screen-lab/Sources/ScreenLab/main.swift` lists every mode).

### Adding a message kind

1. Extend the closest `ChatCompact*Item` factory, or add an item that conforms to `ChatHistoryMessageRow`. Put its admission checks in the factory and add it to the chain in `prepareEntries` before the service and fallback steps. Prepare text and geometry with the existing compact layout helpers.
2. Route it in `compactCandidate`, reuse a drawn component and the shared action routing, and cover hit regions, selection, accessibility and any native media controls.
3. Add the variant to the `chatbubbles` corpus in [screen-lab](../tools/screen-lab/Sources/ScreenLab/Scenes/ChatBubbles.swift). Exercise bubble and list modes, width changes and the interactions that affect the row.
4. Run it with `SCREENLAB_COMPACT_GOLDEN=check`. [ChatCompactFrameGolden](../packages/ChatUI/Sources/ChatUI/ChatCompactFrameGolden.swift) compares measured frames and regions with the fixtures in [CompactFrames](../packages/ChatUI/Fixtures/CompactFrames). Night runs (`SCREENLAB_DARK=1`) have their own fixtures. Check visual changes in both themes.

## 3. Finding the screen behind something on the display

**From visible text** (a screenshot, a bug report): `tools/tgdocs/tgdocs where "<text>"` or `loom find "<text>"` goes from the text to its string key, the `.loom` files that use it and their hosts ([FINDING_CODE.md](FINDING_CODE.md) covers types, hooks, library functions and stack lines too). By hand:
```
iconv -f UTF-16 -t UTF-8 Telegram-Mac/en.lproj/Localizable.strings | grep -n 'Your Account is Frozen'
#   "FreezeAccount.Title" = "Your Account is Frozen";
grep -rln --include='*.loom' 'FreezeAccount.Title' packages
#   packages/PasskeysUI/Sources/PasskeysUI/Loom/passkeys.frozenaccount.loom
grep -rn --include='*.swift' '"passkeys.frozenaccount"' packages Telegram-Mac      # the host or registration
grep -n 'frozenAccount' packages/LoomTelegram/Sources/LoomTelegram/TelegramLibraries.swift   # the library declaration
grep -rln 'frozenAccount\.' --include='*.swift' packages Telegram-Mac                    # its implementation and flow test
```
Text that a host passes as data (`title:` in `LoomScreens.make`) or keys built at run time don't grep as literals; search for the key's prefix.

**From a screen id.** The id is the `.loom` file name: `find packages -name '<id>.loom'`. `$LOOMC tool loom_list_screens '{}'` lists every bundled id (see the quickstart).

**In a running Debug build.**
- `tools/tgdev/tgdev screens` prints the visible Loom screen ids; `tgdev tree` prints the element tree with ids, frames and text; `tgdev shot` saves a PNG ([tools/dev-inspector.md](loom/tools/dev-inspector.md)).
- ⌘⌥L opens the front Loom screen in the editor (`Telegram-Mac/packages-integration/hooks/LoomDebugPreview.swift`). Its **Tree** tab lists the elements, and selecting a node outlines it and moves the caret to its source. Inspect (or ⌥-hover and ⌥-click) jumps from a pixel to its code ([tools/editor.md](loom/tools/editor.md)).
- **Settings > Developer > Loom**: Loom Developer in every build ([tools/loom-developer.md](loom/tools/loom-developer.md)): add-on projects, Telegram's screens edited as overrides and applied live, the Loom demos (downloaded from GitHub on request) and the library, in one workspace; CI builds read the screens' sources from the `loom_macos` channel. Reset Loom Permissions is in every build too; Mockups and Reset Loom Overrides are Debug only. Code that uses the Telegram account runs only after a permission sheet ([tools/editor.md](loom/tools/editor.md)).

**Embedded pieces.** Parts of big screens are documents too (`chat.header.title`, `chat.input.send`, `peer.info.rows`, `main.tabbar`). Native content in them comes from a `Media("<prefix>:…")` factory; grep the prefix (`grep -rn '"chatlist-activity:' packages`) to find the Swift that draws it.

## 4. Fixing a UI bug

### The loop: edit the .loom, see it live, commit

A markup change takes seconds. Don't build, relaunch, run tests or `loom check` for it.

1. Find the document (section 3).
2. Edit the checkout file. A running Debug app built from this checkout re-renders the open screen within a second ([live reload](loom/tools/live-reload.md)). If no Debug app is running, start the last Debug build; don't rebuild for markup.
3. Look at it: `tools/tgdev/tgdev shot --window <id> -o shot.png` (`tgdev windows` lists the ids), or ask the person who asked for the change to look.
4. New text: add the key to `Telegram-Mac/en.lproj/Localizable.strings` (UTF-16) and run `python3 -B tools/l10n gen` (about 2 s). The Debug app reloads the English strings from the checkout too.
5. Commit the `.loom` (and the strings) right away. A beta push of `.loom` edits without a bump ships them as a Loom update ([SHIPPING_BETA.md](SHIPPING_BETA.md#screen-fixes-without-an-app-build)). CI compiles every screen, so a broken document can't ship.

More checks only when the change is more than markup:
- Swift in a library or host: `tools/tgcheck --changed`.
- Logic moved out of a Swift library: `tools/loom-equiv` ([HOW_TO](HOW_TO.md#prove-a-screen-migration-changes-nothing)).
- Engine (`packages/Loom`): its tests and the sentinel check (section 8).

For a build that isn't from this checkout, write your version to the override folder instead. A Debug build reads `~/Library/Application Support/Telegram Loom Screens/<id>.loom` (or the folder in `TG_LOOM_OVERRIDES`) and writes the bundled source next to it as `<id>.default.loom`. An override that fails to compile, or drops a `state` slot of the bundled screen, is rejected and the bundled screen stays. Delete it (or use Developer > Loom > Reset Loom Overrides) to go back. The ⌘⌥L editor does the same: ⌘S writes the override, and "Live" applies every successful compile ([files-and-overrides.md](loom/screens/files-and-overrides.md)). Without any app: `loom shot <id> out.png [--scenario …]` or `LoomLab --shot <file.loom> out.png [set:slot=value] [--dark]` ([tools/loom-lab.md](loom/tools/loom-lab.md)).

Overrides exist only in Debug. Release builds have Loom Developer's screens without an override folder, so they open read-only; CI builds carry no `.loom` sources, so the editor downloads the build's signed sources from the `loom_macos` channel the first time it opens.

### Markup, library or engine?

- **Fix the `.loom`** when the screen asks for the wrong thing: a wrong inset, a missing `.lineLimit(1)`, a wrong token, wrong logic in a handler.
- **Fix the library or host Swift** when the data the screen gets is wrong or stale. Example: a hosted `Media` control redrew only when its own data changed, so selection never reached it. The fix put the selection into the `Media` name.
- **Fix the engine** (`packages/Loom`) when correct markup renders wrong, or several screens show the same fault. An engine fix comes with a `LoomUITests` or `LoomTests` case, an announcement in `../loom-ui-refactoring/announcements/` when shared behaviour changes, and the sentinel check (section 8).
- **Never fix it in TGUIKit** unless it is a crash, a security fix, or the smallest hook a Loom host needs.

### Layout traps

- `.frame(…).padding(…)` puts the padding inside the frame. Use `.margin()` or pad first. Never add `.padding(bottom: 1/2/3)` to make a `Text` taller: a text box is already as tall as its layout.
- **Native elements sit above Loom layers.** Text fields, switches and `Media` views are subviews of the `LoomView`. A card's `.clip()` and corner radius don't clip them, and Loom content drawn "over" them is under them unless it is marked `.aboveNatives()`.
- **A `Media` view redraws only when its element changes.** State it depends on (selection, theme) must be part of its name.
- **Modal content starts at 46 pt** (`LoomModalController.contentTopInset`). Don't add inset overrides, modal subclasses or new `meta` keys to make a screen fit; ask for an engine change when a component is missing.

More: [cheatsheet.md](loom/screens/cheatsheet.md) "Mistakes reviewers keep fixing", and `loom docs troubleshooting`.

## 5. Creating a new screen

A new screen needs a `.loom` document, a per-screen library when it needs app data, declarations for any new library functions, a one-call host or registration, strings and a flow test. Run `loom new screen <area>.<name>` in the package's `Loom/` folder: it writes a starting document with its `.test.loom` and `.mock.json` there.

### Where the logic goes

Write the screen's logic in the `.loom` document. The language has the functions, formatting and state for it (`loom docs start`, `loom docs state`, `loom docs search "<words>"`).

| In the document | In the per-screen Swift library |
|---|---|
| Counts, sizes, percentages, durations and other display values | Reading data through TelegramEngine: a `source` that subscribes to an engine signal (`engine.data.subscribe`, `engine.peers`, …) and sends raw model data. No direct Postbox access; what the engine lacks becomes a TelegramEngine extension in our code, never an edit to `submodules/telegram-ios` |
| Text assembly with `l10n()` and plural forms | Side effects: network calls, navigation, alerts, menus built in Swift, files |
| Sorting, filtering, grouping and section composition | Platform formatters the document can't reproduce exactly (dates in the user's calendar or time zone, currencies) |
| Visibility, enabled flags, selection and validation | Work on a hot path where a Loom function is measurably slower |
| Small state machines that only drive the UI | |

A source sends the model as it is: peers, messages, counts, flags and dates as numbers. It sends no prepared strings or pre-sorted rows. When logic moves out of an existing library, `tools/loom-equiv` records the screen's rendered tree and calls before the change and checks they are identical after it ([HOW_TO](HOW_TO.md#prove-a-screen-migration-changes-nothing)). One library is one commit.

**Reading TelegramEngine directly.** The `telegram` library (`packages/LoomTelegramAPI/Sources/LoomTelegramAPI/TelegramReadLibrary.swift`; each `TelegramReadSource` case is one read) gives documents TelegramEngine reads and live streams without screen-specific Swift.
- **Where it works today:** Loom Developer and the Loom demos provide it, so a document that reads through it shows real data there.
- **Where it doesn't yet:** bundled screens don't get it at runtime until it is wired into `LoomScreens.make`. Until that lands, a bundled screen reads through its own library, and `import telegram` in a bundled screen leaves it empty in the app.

### Worked example: the frozen account notice (PasskeysUI)

**1. The document,** `packages/PasskeysUI/Sources/PasskeysUI/Loom/passkeys.frozenaccount.loom` (shortened):
```
meta presentation = "modal"
meta button = "FreezeAccount.OK"            // the primary button, runs on primary()
meta returnKey = "primary"
meta analytics = "app.frozen_account"

import frozenAccount
import ui

state deadline = "" from frozenAccount.deadline()

on primary() {
    frozenAccount.openAppeal()
    ui.done()
}

Screen {
    VStack(spacing: 15, alignment: .center) {
        Media("lottie:freeze_duck").frame(width: 100, height: 100)
        Text(l10n("FreezeAccount.Title")).font(size: 14, weight: "medium").color(.text).textAlign(.center)
    }.padding(h: 20, top: 20).fillWidth()
    …
}
```
Use prelude components and theme tokens, `l10n("Key")` for every user-visible string, whole-point geometry, and `.id(…)` on anything a test or `ui.reveal` must find. The layout follows [design/README.md](loom/design/README.md).

**2. Declare the library** in its own `extension LoomTelegramLibraries { … }` block in `packages/LoomTelegram/Sources/LoomTelegram/TelegramLibraries.swift`, and add it to `declarations`. One extension per library keeps a summary edit from recompiling every file that names another library in all screen packages. A function's argument names are the array after its name (`LoomFunction("set", ["key", "on"], kind: .action, …)`):
```swift
extension LoomTelegramLibraries {
    public static let frozenAccount = LoomLibrary(name: "frozenAccount", summary: "The notice shown to the current account when Telegram restricts it to read-only mode pending an appeal.", functions: [
        LoomFunction("deadline", kind: .source, access: .app, summary: "Provides the localized date … Returns an empty string when the server supplies no deadline."),
        LoomFunction("openAppeal", kind: .action, access: .app, summary: "Opens the account's configured appeal link …"),
    ])
}
```
Run `loom docs libraries` first: the function you need may already exist. The summaries become the docs, so write them for someone who has never seen the code. Give a function the lowest access that works (`public` only for pure, data-free functions). Announce a new shared library in `../loom-ui-refactoring/announcements/`.

**3. Implement it per screen,** in `FrozenAccountLoomLibrary.swift`:
```swift
enum FrozenAccountLoomLibrary {
    static func make(context: any AccountContextProtocol) -> LoomLibraries {
        let libraries = LoomLibraries([LoomTelegramLibraries.frozenAccount])
        libraries.implementSource("frozenAccount.deadline") { _, _, update in
            update(.string(…))
            return {}                                   // the cancel, run when the screen closes
        }
        libraries.implementAction("frozenAccount.openAppeal") { [weak context] _, _ in
            guard let context else { return }
            PasskeysHooks.shared.openAppealLink(context, appealURL)
        }
        return libraries
    }
}
```
Per-screen state lives in the closures that `make` captures, so it lives exactly as long as the screen. No globals, static stores or associated objects (`lint-hosts.py` rejects them). A source returns its cancel closure, which must dispose every subscription. An action gets its arguments as `[Value]` in declaration order (`args[0].asString`, `.asInt`, `.asDouble`, `.asList`, or `if case .bool(let on) = args[0]`) and replies into the document with `call.send("event", args)`, which runs `on event(…)`. Pure functions use `libraries.implement("x.f") { args in … }` and return a `Value`.

**4. The host** has no logic. Register the id in the package's registration enum (`<Feature>LoomScreens`; its file name varies, e.g. SettingsUI's `SettingsLoomScreens` is in `SettingsLoomScreen.swift`). `grep -n 'register()' Telegram-Mac/packages-integration/hooks/AppActionsInstall.swift` lists every one that `installLoomScreens()` installs; a new enum is added there:
```swift
LoomScreenRegistry.register("passkeys.frozenaccount", bundle: .module) { context, _ in
    FrozenAccountLoomLibrary.make(context: context)
}
```
Callers open it with `LoomScreens.open("passkeys.frozenaccount", context: context, presentation: .modal)`, or get an optional controller from `LoomScreens.controller`/`LoomScreens.modal` ([screens/registry.md](loom/screens/registry.md)). A direct host calls `LoomScreens.make`, which also returns an optional. Pass caller data as `state:`; results come back through `onResult:` (the document's `ui.done(value)`). The other options (`media:`, `images:`, `meta:`, `modal:`) are in [playbook.md](loom/screens/playbook.md) §3.

**5. The package manifest** needs `.product(name: "LoomCore", package: "Loom")` (plus `LoomTelegram` or `LoomUI` when you use them) and the build step: `exclude: ["Loom"]`, `plugins: [.plugin(name: "LoomScreensPlugin", package: "LoomTelegram")]`, tools 5.9. A package that needs TGUIKit as well depends on `SharedCore` (copy `packages/GroupsInCommonUI/Package.swift`; `python3 -B tools/lint-deps` checks it).

**6. Navigation.** Inside the document, `navigate.<x>()` opens app screens. Add a `navigate` function only when it is generic; otherwise make it a library action. In Swift, other features' screens open through `FeatureNavigationHooks`, `LoomScreens.open` or the package's `<Name>Hooks`, never by importing another screen package.

**7. Strings.** Add new keys to `Telegram-Mac/en.lproj/Localizable.strings`. The file is UTF-16 little-endian with a BOM: never append UTF-8 bytes. This appends a key and leaves every other byte as it was:
```
python3 -I -c 'import sys; p="Telegram-Mac/en.lproj/Localizable.strings"; s=open(p, encoding="utf-16", newline="").read(); open(p, "w", encoding="utf-16", newline="").write(s + sys.argv[1] + "\n")' '"My.Key" = "My text";'
```
 `l10n("Key", arg)` formats `%@` arguments, and `plural(…)` handles counts. Then run `python3 -B tools/l10n gen` (or `tools/l10n gen <Target>`), which rewrites each target's `Strings+<Target>.swift` and the Loom key inventory, and commit the result. `python3 -B tools/l10n gen --check --check-translations` is what CI and the pre-commit hook run ([LocalizationArchitecture.md](swift/LocalizationArchitecture.md)).

**8. Trust.** Bundled screens compile and run at `app` trust, and so do Debug overrides. Untrusted documents (widgets in messages, files from chats, plugins) reach only `public` functions ([plugins/README.md](loom/plugins/README.md)).

**9. Test:** a flow test (section 7). For anything with motion, lists or hosted views, also a lab scene or a `LoomUITests` case.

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

Tests are a landing check you run yourself. Neither the Debug build nor CI runs them, and they never block looking at a screen live. Run only the row that matches what you changed:

| What changed | Run | Don't run |
|---|---|---|
| A screen's markup: `.loom`, its mock, English strings | Nothing. Look at it in the running Debug app (`tgdev shot`) and commit ([section 4](#4-fixing-a-ui-bug)). | `loom check`, `loom test`, flow tests, `compile-screens`, `--affected`, package tests, an app build |
| The contract between a `.loom` and its Swift library (a function added, removed or renamed, other arguments) | That screen's flow test: `$T "$PWD" -- --filter <Screen>FlowTests` | the other suites |
| Swift in a package's library or host code | That package's tests, as `tools/tgprecommit` lists them, plus `tools/tgcheck --changed` | engine suites |
| Logic moved from a Swift library into a `.loom` | `tools/loom-equiv check` for those screens ([HOW_TO](HOW_TO.md#prove-a-screen-migration-changes-nothing)) | |
| The engine, `packages/Loom` | `LoomTests`, `LoomUITests`, `$T "$PWD" --affected`, and loom-bench for speed | |

`tools/tgprecommit` follows this table: for a markup-only change it prints "Markup only: no tests". CI compiles every screen, so a broken document can't ship.

### Suites and labs

Engine tests live in `packages/Loom/Tests` (`LoomTests`: compiler and runtime; `LoomUITests`: renderer, lists, overrides, hosts; plus `Loom2DTests`, `Loom3DTests`). Telegram tests live in `packages/LoomTelegram/Tests` (`LoomTelegramTests`: one `<Screen>FlowTests.swift` per screen; `LoomTelegramUITests`: engine features with the Telegram prelude). Feature packages may have their own (`packages/ChatUI/Tests`). Run Loom tests through the shared content-addressed cache, not with a bare `swift test`:

```
T=../loom-ui-refactoring/tools/testcache.sh
$T "$PWD" --affected --plan                    # what your changes since origin/loom would run
$T "$PWD" --affected                           # run that, skipping units with a recorded pass
$T "$PWD" -- --filter FrozenAccountFlowTests   # one class while iterating
$T "$PWD" --compile-screens                    # every screen compiles
```
A pass is recorded only for committed inputs and exit 0, so commit before the run you want to keep. `--all` is for the scheduled full run, not for pushes.

| Proof | Where | When |
|---|---|---|
| **Flow test** | `packages/LoomTelegram/Tests/LoomTelegramTests/<Screen>FlowTests.swift` (copy `FrozenAccountFlowTests`). Compile the real `.loom` with `LoomTelegramLibraries.registry()` and `trust: .app`, stub every function, call `runtime.flush()` after a source update, find elements by `style.id`, call handlers, assert the calls and state. Its first lines list the behaviours it asserts. | A screen's contract or a logic fix in its Swift library, not layout or text. |
| **Fixture test** | `<id>.test.loom` next to the screen, run by `loom test <id>` ([tools/cli.md](loom/tools/cli.md)). | Quick checks of states and taps without Swift. |
| **LoomUITests** | Renderer, list, scroll, override and host behaviour (`ListStabilityHarness` is the list fuzz harness). | Every engine fix. |
| **loom-bench** | Release, links only `packages/Loom`: `tools/loom-bench/build.sh`, then `tools/loom-bench/.build/out/Products/Release/loom-bench <scene>\|all --runs 5`, with `--scroll`, `--resize`, `--listbench <scene>…`; `loom-bench list` shows the scenes. | Engine work: measure here first (minutes cold, seconds warm). |
| **screen-lab** | Release, real hosts, no app: `tools/screen-lab/build.sh` (about 20 min cold), then `tools/screen-lab/.build/out/Products/Release/screen-lab <scene> all --runs 5 --out <dir>`; `screen-lab list` shows the scenes, `--shot <scene> <variant> <out>` captures, `--listbench <set>…` scrolls. | Speed and memory of real screens (chat, chat list, stars), and scenes that need real hosts. |
| **component-lab** | `tools/component-lab/build.sh`, then `component-lab --list`, `<scene> all --out <dir> --both`, `--anim`, `--perf N`. | A TGUIKit component and its Loom replacement ([tools/component-lab.md](loom/tools/component-lab.md)). |
| **LoomLab** | `tools/loom-lab/build.sh`, then `LoomLab --editor-shot <gallery:page or file.loom> out.png [tree] [tap:<id>] [dark]`, `--shot`, `--bench`. | Engine features without the app ([tools/loom-lab.md](loom/tools/loom-lab.md)). |
| **Dev Inspector** | `tools/tgdev/tgdev open/wait/click/type/shot` against a running Debug app ([tools/dev-inspector.md](loom/tools/dev-inspector.md)). | Checking a flow in the real app. |
| **PerfLab** | `-PerfLab <scenario>` in a Debug or Release app ([perflab/README.md](perflab/README.md)): `active-use` for the footprint distribution, `session-soak` for leaks over time. | Memory and long-run behaviour of the whole app. |

**Lab builds.** Each `tools/<lab>/build.sh` takes `LAB_JOBS` (default 4) and `LAB_NICE` (default 10). The owner prefers throughput, so `LAB_NICE=0 LAB_JOBS=<cores>` is fine. Call the scripts instead of a bare `swift build`. Pick the smallest lab that answers the question.

**Warm worktrees.** A fresh worktree builds from scratch, and copying a `.build` doesn't help (SwiftPM keys on absolute paths). Lease a warm slot with `tools/wt-warm.sh ../tm-<you>` and release it with `tools/wt-warm.sh --release ../tm-<you>` once your commits are on origin/loom. `tools/wt-warm.sh --link <worktree>` checks out Loom at the worktree's pin and links the other submodules and core artefacts.

**App builds.** Build the app only when no lab or package test can answer. One app build at a time, Debug only, under `buildlock.sh`, with your own DerivedData:
```
../loom-ui-refactoring/tools/buildlock.sh xcodebuild -workspace Telegram-Mac.xcworkspace -scheme Telegram -configuration Debug \
  -derivedDataPath <scratchpad>/dd-<worktree> MACOSX_DEPLOYMENT_TARGET=12.0 -skipPackagePluginValidation \
  -disableAutomaticPackageResolution build
```
Pass `-skipPackagePluginValidation` so `LoomScreensPlugin` runs non-interactively, and `-disableAutomaticPackageResolution`, which saves about 7 s of planning per build because every package is local (a new local dependency is still picked up); nothing else extra (never `-undefined dynamic_lookup`). `MACOSX_DEPLOYMENT_TARGET=12.0` is a local workaround for Xcode 27 ([XCODE27.md](../XCODE27.md)); the shipped app targets 10.13. To reproduce CI's availability errors for a package, use the Command Line Tools toolchain: `DEVELOPER_DIR=/Library/Developer/CommandLineTools xcrun swift build --target <T> --triple x86_64-apple-macosx10.13 --scratch-path <scratchpad>/<pkg>-1013` in the package folder. Run the app with `TG_ISOLATED_PROFILE=<name>` (lowercase letters, digits and dashes) so it never touches the owner's profile.

**What a fix must prove:**
- a markup-only fix (layout, text, colours in a `.loom`): nothing beyond looking at it in the running app, in the day and night themes;
- a Swift or engine fix: a test that fails without the fix and passes with it (a flow test, a LoomUITests case, or a lab variant that shows the fault before and not after);
- for anything on a hot path, Release numbers (section 8);
- for Swift or engine changes: `testcache --affected` green, `lint-hosts.py` and `python3 -B tools/lint-deps` clean, `tools/l10n gen --check` clean; never commit a `.loomb`.

## 8. Performance rules

The owner's rule: in Release, new code is never slower or heavier than what it replaces, in every measured case. Debug numbers don't count. Normal use (chats, scrolling, panels, settings) stays under about 100 MB footprint, memory returns to its baseline after a screen closes, and every cache is bounded. Don't trade speed for size. Before a perf task, read [engine/optimization-backlog.md](loom/engine/optimization-backlog.md): it lists ideas that were measured and rejected (Metal rendering, flattening rows into one bitmap) and why.

### Core Animation

- **One commit per frame.** Every top-level `CATransaction` on the main thread is its own render-server commit; a transaction opened inside an open one joins it. While a list scrolls, `LoomFrameCommit` (`packages/Loom/Sources/LoomUI/FrameCommit.swift`, driven by `FrameClock`) folds layout, raster completions and host image deliveries into the frame's single commit. Host code that changes layers during scrolling goes through `LoomView.performOnScrollFrame { … }`. Never open a separate top-level transaction or call `CATransaction.flush()` in an update path.
- **A multi-step update is one transaction.** When an update moves rows and layers that depend on them (a history merge with floating avatars, a reply flight), wrap all of it in one outer `CATransaction.begin()`/`commit()`, as `ChatLoomHistoryModel.beginMotion`/`endMotion` do. Layers you drop mid-frame are pooled or kept alive past the commit, so the commit doesn't free them.
- **Don't write unchanged layer properties.** Compare with a value you stored (the renderer keeps `modelOpacity`, `modelCornerRadius` and friends in `Layers.swift`) and skip equal writes. Never read a property back from CA to compare.
- **No implicit animations.** `LoomLayer.action(forKey:)` returns `NSNull` unless an animation was declared. Layers you create in host code must not animate implicitly either (null actions or `CATransaction.setDisableActions(true)`). Animate only through `withAnimation`, `.animation` and `.transition` in the document.
- **No CPU drawing inside the commit.** `draw(_:)`, `display()` and `viewWillDraw` of hosted AppKit views run during the commit and can make it run twice. Rasterise ahead of time, off the main thread, and hand finished images to layers. A hosted view that only shows layers sets `wantsUpdateLayer = true` with an empty `updateLayer()`.
- **Images handed to CA are native and decoded off the main thread.** Decode in the XPC services or on a worker (`ImageDecodeXPC`, `ImageDecodeMainDelivery`), never on main. Hand CA its own format so it doesn't convert in the commit: 8-bit BGRA with premultiplied-first alpha (`kCGImageAlphaPremultipliedFirst | kCGBitmapByteOrder32Little`, `NoneSkipFirst` when opaque), the window's display colour space (`currentDisplayColorSpace`), rows aligned to 64 bytes (`(width * 4 + 63) & ~63`, as `ImageDecodeProtocol` does).

### Rows and lists

- **Draw rows in Loom.** A hosted `NSView` in a row costs AppKit layout, display traversal and responder work for every row. Host native views only for real playback, text input and system controls. Host media as layers rather than views: `LoomView.hostedLayers` (`LoomHostedLayerFactory`, `LoomHostedLayer`), as players do on `MediaPlayerSurface` and the `AVSampleBufferDisplayLayer`s of `SampleBufferPool`.
- **Lazy lists with keyed rows** for anything long, and keyed updates delivered from a background queue (section 6). A drawn row materialises only the parts it draws; keep `Element` at or under its 592-byte budget.
- **No per-row allocations on the paint path.** Prepare text layout and geometry once in the item, off the main thread (`prepareEntries`), cache it by key and width, and reuse it while scrolling. Don't build formatters, attributed strings, paths or images while painting.
- **Hot state in packages.** Packages check exclusivity at run time. State that is written on hot paths is swapped out of the object, changed and written back, so whole-module optimisation can drop the checks.

### Measuring

- **Release labs, instructions first.** Main-thread instruction counts are deterministic, while milliseconds move with load. Note the load average with every number and measure when it is low.
- **Engine changes: loom-bench first** (`--scroll`, `--resize`, `--listbench`; the same scenes run in `screen-lab --engine`). Then screen-lab for real hosts.
- **A/B against the base, with base-vs-base noise.** Never claim a win from one run. Get the base binary without rebuilding: `tools/wt-warm.sh --bin screen-lab` (run it with `SCREENLAB_REPO=../tm-cache-<host>/bin/<sha>/src` so it reads the base `.loom` sources). For scrolling, `python3 -I tools/screen-lab/scroll-gate.py <base-bin> --out aa.json` runs seven A/A pairs, then `python3 -I tools/screen-lab/scroll-gate.py <base-bin> <new-bin> --base-repo <base src> --candidate-repo <your worktree> --noise aa.json --out ab.json` alternates base and new and reports only differences beyond the noise. It covers `chathistoryscroll10000drawn`, `chatlist10000`, `members10k` and `gifts500` (`--scene` picks some). For another list, add a set in `tools/screen-lab/Sources/ScreenLab/ListBenchSets.swift`, or alternate `--listbench <set>` runs of base and new yourself and compare medians of at least three rounds.
- **Useful probes:** `screen-lab --listbench-side <scene> loom --wheel-scroll` prints `wheelCACommitsPerFrame` (should be 1 or less). `screen-lab --chat-update-bench [<n>] --suite <standard|send|avatars|…>` measures history updates. `screen-lab --perf-side <legacy|loom> <scene> <variant> <count>` prints instructions between run-loop activities, and `--loop` gives the median per update for profiling.
- **Profiling a commit:** record a chat scroll with `xcrun xctrace record --template 'Time Profiler' --output <scratchpad>/x.trace --launch -- tools/screen-lab/.build/out/Products/Release/screen-lab --listbench-side history1000 loom --wheel-scroll`, open the trace, and look at what runs under `CA::Transaction::commit()`: drawing, image conversion, layout of hosted views. The same run prints `wheelCACommitsPerFrame`.
- **Memory:** `SCREENLAB_HOLD=<s>` pauses at the measured point and prints the pid, so you can run `leaks <pid> --outputGraph=<file>.memgraph`. screen-lab reports `memoryOpen`, `memoryScroll` and `memoryPeak`. In the app, `-PerfLab active-use` checks the 100 MB goal and `-PerfLab session-soak` finds growth over time ([perflab/README.md](perflab/README.md)). [swift/MemoryAndLifetimes.md](swift/MemoryAndLifetimes.md) covers retain cycles and lifetimes.
- **Engine changes run the regression sentinel** before pushing: `../loom-ui-refactoring/tools/sentinel.sh check --worktree <your worktree>` ([tools/sentinel.md](loom/tools/sentinel.md)). A pixel change, more than 5 % more instructions, or more memory blocks the push unless announced and accepted.
- Numbers and budgets: [engine/performance.md](loom/engine/performance.md).

## 9. Common bugs and how to avoid them

Each entry is symptom → cause → rule. The commit shows the fix.

- **Sublayers missing from a hosted view.** A view hosted outside a displayed window showed nothing from its `NSView` subviews. AppKit attaches a subview's layer to its parent only inside a window. Host a plain `CALayer` and add sublayers to it directly (da51c38807, 2295c03e70).
- **A row didn't grow after its height changed.** A Loom host replaced the table but skipped what the deleted TGUIKit `TableView` did on a height note. A host of `HostedRowView`s redoes the table's work: call `set(item:)` on the row view, then republish (11484a7ce6, `PeerInfoLoomPage`).
- **Avatars blinked when history loaded more messages.** `list.set` committed to CA at the top level before the floating avatars moved, so one frame showed the stale state. Bracket the rows and every dependent layer in one transaction (50d6166f55, section 8).
- **Sponsored photos stayed blurred.** A Loom-drawn card reused a media drawing path but never started the full-size fetch. A drawn card that shows media must opt into automatic download itself (`parameters.automaticDownloadFunc`) and respect Lockdown (749580ad4a).
- **Tests hung on a locked Mac.** A synthetic click into an `NSTextView` waits for a real mouse-up, which never comes while the session is locked. Skip such tests when `CGSessionCopyCurrentDictionary()["CGSSessionScreenIsLocked"]` is true, or test the logic without the text view (7ab0bf3497).
- **"Unused" code wasn't dead.** A cleanup removed add-only disposables, a session and observers that nothing read, which ended subscriptions and broke features (174aec8d60, a29cda899b, 796edb9298). Objects whose `init` or `deinit` has side effects are lifetimes. Before deleting anything, grep the `.loom` files, `tools/`, the tests and string-based lookups (image names, selectors).
- **CI failed on macOS 10.13 after a warnings cleanup.** Deprecation warnings were "fixed" by moving to 10.14–11 APIs without availability checks (f7ceb026dc, fixed by 9f6f20c0ba). Keep the old API or gate the new one with `#available` and a fallback, and reproduce CI locally with the 10.13 triple (section 7).
- **CI localization failed.** A target's string usage changed but its generated `Strings+<Target>.swift` didn't. Run `python3 -B tools/l10n gen` after adding, removing or moving keys (Swift or `.loom`), and check with `tools/l10n gen --check --check-translations`.
- **A modifier with a block did nothing.** `.onScroll { }`, `.onAppear { }` and other unknown action modifiers used to compile silently to a tap handler. They are compile errors now (6b68a469ba). Look modifiers up with `loom docs <name>` instead of guessing SwiftUI names.
- **A clean checkout of origin/loom broke.** A landing committed absolute symlinks in place of 12 submodule gitlinks (ec09fb2234, fixed by 0f814e3650). Stage explicit paths and run the pin check before pushing (section 11). The shared config's `diff.ignoreSubmodules=all` hides gitlink moves, so pass `-c diff.ignoreSubmodules=none`. A `git reset --hard` or `checkout` empties symlinked submodules such as `third-party/widget-sandbox`; relink them, never commit them.
- **A crash on a background queue.** A background signal held the last reference to the chat list, so it deinitialised on `PrepareQueue` (a50fc14e46). Background closures capture weakly, and UI objects are released on main.
- **Every push was blocked.** An engine commit broke tests on a clean origin/loom (21e77397a4, fixed by 3393bec9fd), and moved APIs left package tests that no longer compiled (62df297ff9). Run `testcache --affected` before pushing, and build the tests of dependent packages after moving an API.
- **A flow test found no row.** Lazy `List` rows exist only near the viewport. Realise them (give the runtime a viewport, or scroll) before looking them up (b4788030c5).
- **Duplicate declarations after a merge.** A union or "keep both" merge duplicated a declaration (postmortems). Merge the names by hand and build what you merged.
- **Failing tests were pushed.** A `grep … && git push` chain treated test output as a pass. Push only on an explicit pass (exit status, `pushed <sha>` from push-worktree).

## 10. Untrusted data and XPC services

- **Rule:** bytes from the network, chats, files, widgets or plugins are parsed only in a sandboxed XPC helper. The app sends bounded input and admits only bounded, validated results (pixel buffers with checked sizes, plain records). It never falls back to parsing in-process when the helper fails, times out or rejects the input: it shows the placeholder.
- **Services** live in `Telegram-Mac/<Name>Service/` (`main.swift`, `Info.plist`, `<Name>Service.entitlements`), each with a server module and a client package: `ImageDecodeService` (`ImageDecodeXPC`: images, GIF frames), `MediaDecodeService` (`MediaDecodeXPC`: WebM, video thumbnails), `AudioDecodeService`, `DocumentService`/`DocumentFastService` (`DocumentXPC`: documents, vCards, SVG), `LottieRenderService` (`LottieRenderXPC`), `CodeHighlightService`, `WidgetService` (`WidgetRenderXPC`, `WidgetEngineXPC`), `LoomAssetService` (plugin assets), `LoomCompileService` (`LoomCompilerXPC`: compiling untrusted `.loom`), `ModelPreviewService` (3D models), `LiveCaptionsService`.
- **Adding parsing:** extend the matching service and its client, with input caps, output caps and a watchdog, and keep the app-side code free of the parser. A new service copies the shape of a small one such as `CodeHighlightService`: `Telegram-Mac/<Name>Service/` with `main.swift`, `Info.plist` and its own `<Name>Service.entitlements`, a server module, a `packages/<Name>XPC` client, an XPC service target in `Telegram.xcodeproj` embedded through the app's "Embed XPC Services" phase (and the share extension's, when it uses it), and a Release smoke run in the real app before it ships.
- **Loom documents from outside** (plugins, widgets, files) are source only, compiled in `LoomCompileService` at `user` or `untrusted` trust. Never accept external `.loomb` (plugin export strips them); the only bytecode from outside the bundle is Telegram's own screen updates, signed with the app's update key for one build ([engine/security.md](loom/engine/security.md#downloaded-first-party-screens-telegram)). Code on document execution paths (decoder, runtime, VM) stays memory-safe Swift; the remaining unsafe constructs are inventoried in [engine/unsafe.md](loom/engine/unsafe.md).
- Security model of Loom documents: [engine/security.md](loom/engine/security.md).

## 11. Landing

**Work in your own worktree,** never in the shared checkout, where other sessions keep uncommitted files:
```
export GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=diff.ignoreSubmodules GIT_CONFIG_VALUE_0=all
git -C ../telegrammacos -c fetch.recurseSubmodules=false fetch origin loom
git -C ../telegrammacos worktree add --detach ../tm-<you> origin/loom
```
Or lease a warm one for anything you will build (section 7). Keep local configuration for linked worktrees in each worktree. Use `tools/wt-warm.sh --link` to prepare the app's build inputs. A `git checkout` may turn symlinked submodules back into empty folders, so rerun the preparation after switching revisions.

**Engine changes.** Create a branch in `packages/Loom`, commit the engine changes there, and push them to `TelegramMessenger/Loom`. Then stage `git add -- packages/Loom` in Telegram and commit the new gitlink. CI runners must be able to fetch the pinned engine commit.

**Dictator changes.** `tools/agent-harness` is the `TelegramMessenger/Dictator` submodule. `tools/wt-warm.sh --link` leaves it empty, so check it out in your worktree with `git submodule update --init --recursive -- tools/agent-harness`, commit there, push to Dictator's `main`, then stage `git add -- tools/agent-harness` in Telegram and commit the new gitlink.

**Commit:** author `tmacos` with an empty email (`git -c user.name=tmacos -c user.email= commit`; `git var GIT_AUTHOR_IDENT` must start with `tmacos <>`), Dubai time (`TZ=Asia/Dubai`), no `Co-Authored-By` or "Generated with" lines. Stage explicit paths, never `git add -A`. In a worktree you share, commit only your paths: `git commit --only -m "…" -- <paths>`.

**Before pushing, check that no pin moved by accident** (section 9):
```
git -c diff.ignoreSubmodules=none diff --raw --ignore-submodules=none origin/loom HEAD | awk '$2=="120000" || $1==":160000" || $2=="160000"'   # must print nothing you didn't mean
git ls-tree -r HEAD submodules third-party tools/agent-harness | awk '$1=="120000"' | grep -v AppCenter      # no symlinked submodules (the AppCenter framework links are real)
git ls-tree HEAD packages/Loom tools/agent-harness
```

The Loom and Dictator entries must have mode `160000` and show the intended pins.

**Commit messages** say what changed for the user and how it was proved: what was wrong, the cause, the fix, and the evidence (tests, lab variants, numbers).

**Push through the queue** from the coordination repo, under bash:
```
cd ../loom-ui-refactoring
TELEGRAMMACOS=<your worktree> bash tools/push-worktree.sh <sha>...
```
It cherry-picks your commits onto origin/loom in the machine's push worktree, deletes any `.loomb` a commit carries, union-merges pure insertions into the library registry, runs `lint-hosts.py` and `testcache --affected`, and pushes, batching with other waiting pushes. It prints `pushed <sha> …` on success; other conflicts stop it and leave the worktree for you. The pre-push hook also refuses conflict markers, host logic, SharedCore member dependencies and `.loomb` files.

**Never force-push, never rewrite origin/loom.** A rejected push is a race: let push-worktree rebase it.

**Coordination:** tasks are `S-`, `E-`, `K-` ids in `tasks/`. `tools/claim.sh <ID> <agent>` claims one, and `tools/done.sh <ID> <sha> "<evidence>"` finishes it; keep a dated note in `claims/<ID>.md` for every step that matters. Read new files in `announcements/` after `tools/sync.sh`, and announce engine changes before making them. Owner bugs (`notes/owner-bugs/README.md`) come before everything else. Never edit the tools in the shared coordination clone in place: running scripts read themselves by byte offset.

## 12. Do and don't

- **Don't improve legacy UI.** No perf work, refactors, accessibility passes or polish in TGUIKit, legacy controllers or row items. Allowed: deleting code, the smallest hook a Loom host needs, minimal crash or security fixes.
- **No logic in hosts.** Validation, formatting, navigation and confirmations go in the `.loom` or the library (`lint-hosts.py`).
- **No comments in code** except task markers (`//TODOLANG`, `//TODOLOOM(<id>)`). Flow tests open with the list of behaviours they assert; that is the one exception.
- **Never run the Debug app on the owner's profile.** Always set `TG_ISOLATED_PROFILE=<name>`.
- **`Localizable.strings` is UTF-16.** Never append UTF-8 to it, and regenerate the accessors after changing string usage.
- **Hubs:** keep feature code out of `TGUIKit`, `TelegramTheme`, `TelegramContext`, `Localization`, `TelegramUtils`, `InAppSettings`, `InputDataUI`. No screen package depends on another screen package.
- **No new meta keys, modal subclasses or inset overrides** to make a screen fit.
- **Don't run a bare `swift test` on `packages/Loom` as a pre-push check, or `testcache --all` before a push;** use `--affected`. A bare run is fine for extra fuzz seeds ([list-stability.md](loom/engine/list-stability.md)), which the cache would skip.
- **Don't build the app in Release, and don't build it more than needed:** labs and package tests first, one Debug build under buildlock.

## 13. Further reading

- [docs/loom/README.md](loom/README.md): the index of everything Loom.
- `loom docs` (start, state, layout, lists, overlays, input, controls, animation, testing, troubleshooting, recipes, …), [telegram-language-notes.md](loom/telegram-language-notes.md) and [prelude.md](../packages/LoomTelegram/Sources/LoomTelegram/Resources/prelude.md).
- [agents.md](../packages/Loom/Sources/LoomCompiler/Docs/agents.md): the `loom_*` agent tools, also available as `$LOOMC tool <name> '<json>'` (see the quickstart).
- [cheatsheet.md](loom/screens/cheatsheet.md) and [playbook.md](loom/screens/playbook.md): components, host options and component mappings.
- `../loom-ui-refactoring/AGENTS.md`: the coordination protocol; `notes/postmortems.md`: incidents and the rules they produced.

## 14. Glossary

| Term | Meaning |
|---|---|
| `S-<n>`, `E-<n>`, `K-<n>` | A screen task, an engine task in `packages/Loom`, and a component task (a TGUIKit view replaced by a Loom component, proved in component-lab). |
| Trust (`untrusted` < `user` < `app`) | What a document may call. Bundled screens and Debug overrides: `app`. User and agent documents outside Debug: `user`. Widgets in messages and other outside documents: `untrusted`. Checked at compile, load and run time. |
| Access (`public` < `user` < `app`) | The level a library function requires; a document reaches functions at or below its trust. |
| Host | The Swift that shows a document: `LoomScreens.make` → `LoomScreenController` / `LoomModalController` / popover, `LoomEmbeddedScreen`, or a custom host such as `ChatListLoomBody` or `ChatLoomHistoryListHost`. |
| Library / source / action | A named set of functions a document imports. A source keeps a `state … from` slot live; an action has effects; pure functions return values. |
| Prelude | The Telegram components compiled with every app document (`packages/LoomTelegram/Sources/LoomTelegram/Resources/prelude.loom`). |
| Override | A Debug-only replacement document in the overrides folder, reloaded live. |
| `.loomb` | The compiled, validated binary of a `.loom`; a build product of `LoomScreensPlugin`, never committed. |
| `Media("prefix:…")` | An element whose content is a native view or layer from a host factory (`chathistory:`, `lottie:`, `chatlist-activity:`). |
| Gate | A Release lab verdict (`gate: pass`) against the base or the legacy code. |
| Sentinel | The background regression checker that measures every scene and bench on origin/loom. |
| Atlas, Lyra, Vega, Orion | The machines that run agent teams; agent names are `<Machine>-<n>` or `telegrammacos-<id>`. |
