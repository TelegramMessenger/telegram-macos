# AGENTS.md

Guidance for coding agents in this repository. Every agent loads this file, so it holds only the rules and where to look. The linked documents have the details.


## Rules
- **The UI is Loom.** Almost every screen is a `.loom` document in `packages/<Pkg>/Sources/<Pkg>/Loom/<id>.loom`. A Swift host only shows it (`LoomScreens.make`, `LoomScreenRegistry`). The screen's logic is written in the document: formatting, text assembly, sorting, filtering, grouping, visibility, validation and small UI state machines. Its per-screen Swift library only reads app data through TelegramEngine (`source` functions) and performs side effects (navigation, network, alerts). The Loom layer never touches Postbox directly: a read or write the engine lacks becomes a TelegramEngine extension in our code, not a Postbox call in a library. It hands raw model data, and the document derives everything it shows. Never put logic in the host (`lint-hosts.py` enforces it).
- **Loom markup changes take seconds.** Edit the checkout `.loom`; the running Debug app re-renders it live. Look at the result right away with `tools/tgdev/tgdev screens` and `tools/tgdev/tgdev shot --window <id> -o <file>.png`, fix what the picture shows, and commit. No app build, relaunch, tests or `loom check` for a markup-only change (CI compiles every screen). **Live first, always:** any visible change that can be made in `.loom` is made live in the running app before anything else. Rebuild and relaunch only for Swift changes, and build those in the background while the markup keeps iterating live; never relaunch for markup. New English strings reload live too; run `python3 -B tools/l10n gen` (2 s) ([START_HERE §4](docs/START_HERE.md#4-fixing-a-ui-bug)).
- **Loom is a submodule.** Run `git submodule update --init -- packages/Loom` before building. Commit engine changes inside `packages/Loom`, push them to `TelegramMessenger/Loom`, then stage and commit the new gitlink in Telegram with `git add -- packages/Loom`.
- **Dictator is a submodule at `tools/agent-harness`.** Run `git submodule update --init --recursive -- tools/agent-harness` before building it (agent-desktop is its own submodule). Commit inside `tools/agent-harness`, push to `main` of `TelegramMessenger/Dictator`, then stage and commit the gitlink with `git add -- tools/agent-harness`. Files Telegram generates into Dictator (`assistant-guide`, the duck rig) take the same path. The agent bridge Telegram links, `LocalAgent` and `AgentAccessibility`, lives in Dictator's `Packages/`, so Telegram builds need the submodule; its strings stay in `Localizable.strings`, and `tools/l10n gen` writes its `Strings+<Target>.swift` into the submodule.
- **Never improve legacy UI.** This covers TGUIKit views and the remaining legacy controllers and row items: no perf work, refactors, accessibility passes or polish. Allowed: deleting code, the smallest hook a Loom host needs, minimal crash or security fixes.
- **No unsafe code, in any case.** Never add `Unsafe*Pointer`/`Unsafe*BufferPointer`, `withUnsafe*`, `withUnsafeTemporaryAllocation`, `unsafeBitCast`, `unsafeDowncast`, `Unmanaged`, `assumingMemoryBound`/`bindMemory`/`withMemoryRebound`, `loadUnaligned`/`copyMemory`, `@exclusivity(unchecked)`, `-enforce-exclusivity=unchecked` or `nonisolated(unsafe)`, not for speed, not with bounds checks, not in a package, the engine or a tool. Use `Array`, `Data`, `Span`/`MutableSpan` (gated with `#available`) and plain indexing. Code that already has unsafe constructs is being removed (`docs/loom/engine/unsafe.md`); never add to it. A pull request that adds any of them is rejected or reverted.
- **No comments in code** except task markers such as `//TODOLANG` (a string that needs localization) and `//TODOLOOM(<id>)`. Use clear names instead.
- **The deployment target is macOS 10.13.** CI archives the app and verifies that its x86_64 slice loads on 10.13. Local builds pass `MACOSX_DEPLOYMENT_TARGET=12.0` only because Xcode 27 refuses lower targets, so a green local build doesn't prove availability. Gate newer APIs with `#available` and a fallback. Never "fix" a deprecation warning by switching to a newer API.
- **Untrusted bytes are parsed only in XPC helper services** (`Telegram-Mac/<Name>Service`, clients in `packages/<Name>XPC`). That covers images, media, documents, Lottie, widgets and plugin assets. The app accepts only bounded, validated results ([START_HERE §10](docs/START_HERE.md#10-untrusted-data-and-xpc-services)).
- **Strings:** `Telegram-Mac/en.lproj/Localizable.strings` is UTF-16, so never append UTF-8 to it. After adding a key or changing the keys a target uses, run `python3 -B tools/l10n gen` and commit the generated `Strings+<Target>.swift`. CI fails on stale output.
- **Performance and memory:** one Core Animation commit per frame, no CPU drawing in a commit, native images decoded off the main thread, Release lab numbers before any speed claim. Normal use stays under about 100 MB footprint ([START_HERE §8](docs/START_HERE.md#8-performance-rules)).
- **Build light:** run package tests and labs first, and at most one Debug app build at a time. Command-line `xcodebuild` needs `-skipPackagePluginValidation`. Never run the app on the owner's profile: always set `TG_ISOLATED_PROFILE=<name>`.
- **Commits:** author `tmacos` with an empty email, Dubai time (`TZ=Asia/Dubai git -c user.name=tmacos -c user.email= commit`). No `Co-Authored-By` or "Generated with" lines. Stage explicit paths. Never commit `.loomb` files, symlinks in place of submodule gitlinks, or pin moves you didn't intend ([START_HERE §9](docs/START_HERE.md#9-common-bugs-and-how-to-avoid-them)).


## Where to look
Read [docs/START_HERE.md](docs/START_HERE.md) before your first task. Loom work is coordinated in `../loom-ui-refactoring`, which holds the claims, test cache and push queue. Its `AGENTS.md` is the protocol.

| Task | Read |
|---|---|
| **Start here for any question** | `tools/tgdocs/tgdocs search "<words>"` (every doc, module card and recipe), `how "<task>"` (recipes), `module <Name>` (any package: purpose, deps, screens, hooks, tests), `where "<text, key, screen id, lib.fn, Type>"` (the code behind it); offline, cached, `--json` |
| Port a feature, screen, animation or logic from telegram-ios | `tgdocs ios "<feature, iOS key or type>"` (iOS files, strings mapped to ours, macOS counterparts), [PORTING_FROM_IOS.md](docs/PORTING_FROM_IOS.md) |
| Check a change before committing | `tools/tgcheck --changed` (typecheck touched targets and the app in seconds; `--flavour release` for `#if !DEBUG`/`APP_STORE` code), `tools/tgprecommit` (pre-commit checks and the tests to run); tgdocs as MCP tools via `.mcp.json` ([HOW_TO](docs/HOW_TO.md#check-a-change-before-committing)) |
| Loom language and engine docs only | `loom docs search "<english words>"`; `loom docs <id>` prints one section (8 KB pages) |
| Find the code behind something on the display (a string, a screenshot) | [START_HERE §3](docs/START_HERE.md#3-finding-the-screen-behind-something-on-the-display) |
| Fix a UI bug: live reload, markup or engine | [START_HERE §4](docs/START_HERE.md#4-fixing-a-ui-bug), [tools/live-reload.md](docs/loom/tools/live-reload.md) |
| Create a screen, modal or panel; add a library function | [START_HERE §5](docs/START_HERE.md#5-creating-a-new-screen), [screens/cheatsheet.md](docs/loom/screens/cheatsheet.md), `loom docs start` ([language docs](packages/Loom/Sources/LoomCompiler/Docs/start.md)), [telegram-language-notes.md](docs/loom/telegram-language-notes.md) |
| Chat history and message bubbles | [START_HERE §2](docs/START_HERE.md#2-chat-history-and-message-bubbles) |
| Tests: which ones a change needs (none for markup), flow tests, labs | [START_HERE §7](docs/START_HERE.md#7-testing) |
| Measure or improve performance | [START_HERE §8](docs/START_HERE.md#8-performance-rules), [engine/performance.md](docs/loom/engine/performance.md), [engine/optimization-backlog.md](docs/loom/engine/optimization-backlog.md) |
| Bugs agents keep making | [START_HERE §9](docs/START_HERE.md#9-common-bugs-and-how-to-avoid-them) |
| Layers, hubs, dependency rules, where new code goes | [ARCHITECTURE.md](docs/ARCHITECTURE.md) |
| Fix a crash from a crash report (symbols, dSYMs) | [CRASH_REPORTS.md](docs/CRASH_REPORTS.md) |
| Land a change | [START_HERE §11](docs/START_HERE.md#11-landing) |
| See and drive the running Debug app (open, screenshot, element tree, click and type) | [tools/dev-inspector.md](docs/loom/tools/dev-inspector.md) |
| Drive Loom Developer projects from Claude Code, Codex, or the CLI | [tools/loom-dev-mcp.md](docs/loom/tools/loom-dev-mcp.md) |
| Show a design mockup in the Debug app | [tools/mockups.md](docs/loom/tools/mockups.md) |
| Design new or changed UI (modals, settings pages, empty states, colors, spacing) | `loom docs design` (measured tokens and compiled snippets), [design/README.md](docs/loom/design/README.md) |
| Strings and the generated accessors | [swift/LocalizationArchitecture.md](docs/swift/LocalizationArchitecture.md) |
| Add, remove or break a package dependency | [HOW_TO](docs/HOW_TO.md#add-remove-or-break-a-dependency), `python3 -B tools/lint-deps` |
| Subscriptions, caches, observers, timers, leaks | [swift/MemoryAndLifetimes.md](docs/swift/MemoryAndLifetimes.md) |
| UI state with SwiftSignalKit | [swift/StateWithSignals.md](docs/swift/StateWithSignals.md) |
| A lifecycle: start/stop, request/response, retry, timers, calls, recording, playback, payments | [STATE_MACHINES.md](docs/STATE_MACHINES.md) |
| Untrusted parsing and the XPC services | [START_HERE §10](docs/START_HERE.md#10-untrusted-data-and-xpc-services) |
| HLS (adaptive) video playback | [packages/HLSPlayback/README.md](packages/HLSPlayback/README.md) |
| Everything about Loom (engine, tools, plugins) | [docs/loom/README.md](docs/loom/README.md) |
| Ship a beta | [SHIPPING_BETA.md](docs/SHIPPING_BETA.md) |


## Architecture

### Project structure
- **Telegram-Mac/** - The thin app target: launch and hook installation (`app/`), the concrete `AccountContext` (`account/`), hook installers and bridges (`packages-integration/`), the XPC helper services (`<Name>Service/`), strings (`en.lproj/Localizable.strings`)
- **packages/** - Swift packages; almost every feature and screen lives here
- **packages/Loom/** - The UI engine checkout pinned to a commit of `TelegramMessenger/Loom`
- **tools/agent-harness/** - Dictator, the agent harness app, pinned to a commit of `TelegramMessenger/Dictator`; it builds against `packages/` and has agent-desktop as its own submodule
- **packages/LoomTelegram/** - Telegram's Loom host profile: prelude, library declarations and the screen build plugin
- **packages/LoomTelegramCLI/** - The `loomc-telegram` executable behind `tools/loom/loom`
- **TelegramShare/** - Share extension
- **submodules/** - Core libraries and telegram-ios shared code (TelegramCore, Postbox, SSignalKit)
- **core-xprojects/** - Native framework build projects (OpenH264, FFmpeg, WebRTC, etc.)
- **tools/** - The `loom` CLI, labs (`screen-lab`, `loom-bench`, `component-lab`, `loom-lab`), `tgdev`, `l10n`
- **docs/** - Guides, not part of any target

### Main modules
These are the modules you will touch most. Find anything else with `grep -rn "func NameController" packages`.

| Module | Use it for |
|---|---|
| `Loom` | The engine: `LoomCore` (values, bytecode, runtime, layout), `LoomCompiler` (the language), `LoomUI` (`LoomView`, renderer), `LoomTools`, `Loom2D`, `Loom3D`, `LoomAudio` |
| `LoomTelegram` | `prelude.loom` (Telegram components), `Resources/TelegramLibraries.json` (library declarations), `LoomScreensPlugin` (compiles `Loom/` folders; `.loomb` is a build product) |
| `InputDataUI` | Loom screen hosts and their infrastructure, including `LoomScreens.make`/`open`, `LoomScreenRegistry`, `LoomScreenController`, `LoomModalController`, and `LoomEmbeddedScreen` |
| `FeatureNavigation`, `FilePanelHooks`, `HiddenChatHooks`, `PeerAvatarHooks`, `SceneEffectHooks` | Shared feature contracts, imported by their callers and installers |
| `TGUIKit` | The legacy chrome Loom hosts stand on: `Window`, `ViewController`, `NavigationViewController`, `MajorNavigationController`, `Modal`, `ProgressModal`, the navigation bar views, `SectionViewController`, `StackedBarView` and the list scroll types (`TableScrollState`, `UpdateTransition`). Frozen except for Loom hooks and crash fixes |
| `TelegramContext` | `AccountContextProtocol`; packages take `any AccountContextProtocol` |
| `Localization` | The lookup runtime behind the per-target `L` accessors that `tools/l10n gen` writes |
| `TelegramTheme` | The `theme` global, `TelegramPresentationTheme`, `deliverOnPrepareQueue` |
| `ColorPalette`, `TelegramIconsTheme` | Palette colors and `theme.icons` |
| `InAppSettings` | App preferences stored in Postbox, `FastSettings` |
| `TelegramUtils` | Telegram helpers shared by many features (formatting, peer status text, `bestWindow`) |
| `FoundationUtils`, `Strings`, `DateUtils`, `ObjcUtils` | Pure helpers with no Telegram UI |
| `TelegramMedia`, `TelegramMediaUtils`, `TelegramMediaResources` | Players, media fetching and saving, media resources |
| `ImageDecodeXPC`, `MediaDecodeXPC`, `DocumentXPC`, `LottieRenderXPC`, `WidgetRenderXPC`, ... | Clients of the XPC helper services |
| `AlertsUI`, `AvatarUI`, `ShortPeerRow`, `SelectPeersUI`, `InputView`, `InlineStickerLayer` | Alerts, avatars, peer rows, peer pickers, text input, inline custom emoji |
| `ChatModeTypes`, `ChatHistoryModel`, `MessageUtils`, `MessageTextUtils` | Chat and message model shared by several screens |
| `ChatUI`, `ChatListUI`, `SettingsUI`, `PeerInfoUI` | The big screens: chat, chat list, settings, peer info |
| `PremiumUI`, `StarsUI`, `StoriesUI`, `CallsUI`, `GalleryUI`, `WalletUI`, ... | One `*UI` package per feature |

### Adding a feature
- Add the screen to the package it belongs to. Create a new package only for a standalone multi-file feature: copy `packages/GroupsInCommonUI/Package.swift`, add the package to the `Packages` group and link it to the `Telegram` target
- A screen is a `.loom` document in the package's `Loom/` folder that holds its logic, a per-screen `<Feature>LoomLibrary.swift` that only reads data and runs side effects, and a host that only calls `LoomScreens.make` or registers the id ([START_HERE §5](docs/START_HERE.md#5-creating-a-new-screen))
- App-only code (`AccountContext`, app singletons) is reached through a `<Name>Hooks` struct in the package, installed from `Telegram-Mac/packages-integration/hooks/` and `app/main.swift`
- Shared hooks go in the package that owns the contract. Give a new shared contract its own small package when its callers differ from those of existing contracts. Keep `InputDataUI` hooks specific to screen and menu hosting
- Other features' screens are opened through `FeatureNavigationHooks`, `LoomScreens.open(id)` or `navigate.*` in a document, never by importing the package
- Release builds compile packages with `-Osize`. A package on a hot path (chat, chat list, media, calls) is listed in `buildbox/swift-optimization.xcconfig` to stay at `-O`

### Dependencies
`python3 -B tools/lint-deps` checks every `packages/*/Package.swift` against these rules in about a second. CI runs it with `--ci` and fails on any violation that isn't recorded debt in `tools/lint-deps.baseline.json`. Recipe: [HOW_TO](docs/HOW_TO.md#add-remove-or-break-a-dependency).
- Declare exactly the modules your sources import. An unused declaration fails (`--fix-unused` removes it; one kept only for linking needs an allow entry), and so does an import that only works through someone else's dependency
- A new dependency needs a reason: `"Target -> Product": "<one line>"` in `tools/lint-deps.allow.json`. Edges to hubs, `SharedCore` and Loom, and to modules the target already reaches, need none
- **No `*UI` package depends on another `*UI` package** (owner rule, 2026-12-06), so editing one screen or feature never rebuilds another. A `*UI` package may depend only on the hubs and the shared components listed in `SHARED_COMPONENTS` in `tools/lint_deps.py` (`AlertsUI`, `AvatarUI`, `ShortPeerRow`, `SelectPeersUI`, `InputView`, `InlineStickerLayer`). Open another feature with `LoomScreens.open`, `FeatureNavigationHooks` or a hooks struct; put code two features share in a package that isn't a `*UI` package. `lint-deps` enforces it (`ui_to_ui`); the remaining edges are recorded debt that only shrinks, and a new edge or a new shared component needs the owner's review
- Hubs (`TGUIKit`, `TelegramTheme`, `TelegramContext`, `Localization`, `TelegramUtils`, `InAppSettings`, `InputDataUI`, `SharedCore`) take no feature dependencies. A hub API change recompiles about 90 packages
- A package that needs both Loom and TGUIKit depends on `SharedCore` and imports its members (TGUIKit, TelegramCore, Postbox, SwiftSignalKit, ...) through it, never declaring a member directly
- Foundation packages (`FoundationUtils`, `Strings`, `DateUtils`, `ObjcUtils`) and `*XPC` packages pull in no UI, `*Share` products are for the share extension only, and packages form no cycles
- `--update-baseline` only shrinks the debt. Recording new debt (`--accept-new`) needs the owner's review

### Moving code into packages
- Packages enforce runtime exclusivity (the app has it off), so `inout` access conflicts can trap after a move
- `BETA`/`STABLE`/`ALPHA`/`APP_STORE` are false in packages in Xcode UI builds; only `buildbox/build-mac.sh` sets them
- App extensions such as `Peer.isForum` and `Peer.displayLetters` shadow TelegramCore members; in a package, call them through hooks


## Shipping a beta
A beta starts when `beta` is pushed to `origin`. Follow [docs/SHIPPING_BETA.md](docs/SHIPPING_BETA.md) step by step: bump the build number with a `Changelog:` when Telegram changes. Before pushing, show the user the notes from `python3 -I buildbox/beta-notes.py .`, and push only after the user confirms them. A push that only edits existing `.loom` screens, without a bump, ships them as a Loom update instead of an app build ([SHIPPING_BETA.md](docs/SHIPPING_BETA.md#screen-fixes-without-an-app-build)).
