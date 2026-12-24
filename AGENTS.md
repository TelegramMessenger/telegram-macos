# AGENTS.md

Guidance for coding agents in this repository. Every agent loads this file, so it holds only the rules and where to look. The linked documents have the details.


## Rules
- **Loom migrations should remove Swift.** Move all screen logic and presentation into the `.loom` document and delete the Swift code it replaces in the same change. Prefer existing Loom components, spans, theme icons and modifiers. Replacing a bitmap with a new Swift view, layer, mask or formatting helper still leaves the UI in Swift. Keep Swift limited to raw data, side effects and the smallest necessary platform bindings. If Loom lacks a capability, describe the gap and prefer a reusable Loom primitive over a screen-specific Swift workaround.
- **The UI is Loom.** Almost every screen is a `.loom` document in `packages/<Pkg>/Sources/<Pkg>/Loom/<id>.loom`. A Swift host only shows it (`LoomScreens.open`). The document header says what the screen needs (`requires account, peerId`). The screen's logic is written in the document: formatting, text assembly, sorting, filtering, grouping, visibility, validation and small UI state machines. Its per-screen Swift library only reads app data through TelegramEngine (`source` functions) and performs side effects (navigation, network, alerts). The Loom layer never touches Postbox directly: a read or write the engine lacks becomes a TelegramEngine extension in our code, not a Postbox call in a library. It hands raw model data, and the document derives everything it shows. Never put logic in the host (`lint-hosts.py` enforces it).
- **Screen libraries only shrink (owner rule, 2026-12-18).** A `*LoomLibrary.swift` holds engine reads and side effects and nothing else, written in the shortest shared form. Use the typed bindings generated from `TelegramLibraries.json`, the shared `app.*` libraries (config, premium, navigation, copy, toast) and the shared record encoding and engine-call helpers. Never hand-decode arguments, hand-pack `[String: Value]` records, or re-implement a shared action in a screen library. Every change to a library must leave it shorter or equal; new screens start from the shared helpers. A library over 500 lines needs a reason in `tools/lint-libraries.allow.json`. `python3 -B tools/lint-libraries --ci` enforces the size ratchet and the banned patterns, and its baseline only shrinks ([HOW_TO](docs/HOW_TO.md#shrink-a-screen-library)).
- **No hand-written screen registrations (owner rule, 2026-12-21).** A screen is known from its `.loom` document: never add `LoomScreenRegistry.register` or `registerScreen` calls in Swift. Its header says what it requires, its `state` slots are the parameters, and a library named by `binding` in `TelegramLibraries.json` is bound by itself ([registry.md](docs/loom/screens/registry.md)). `python3 -B tools/lint-screen-registrations --ci` fails on any registration and on a bound class that can't be found by name.
- **Swift only shrinks; old code is deleted, never moved (owner rule, 2026-12-19).** Delete the old code a migration replaces, together with its tests, labs and benches. Moving a type to another package is not a deletion. Each unit (a package's sources, its tests, the app target, a tool) keeps at most its recorded Swift line count and the total keeps falling: `python3 -B tools/lint-swift-size --ci` enforces it, and after a deletion `--update-baseline` lowers the ceilings. A unit that must grow needs a reason in `tools/lint-swift-size.allow.json`.
- **Use skin contracts for every new feature, UI change and migration.** Keep layout, state, bindings and actions in the core `.loom` document. Compose existing [contracts](packages/LoomTelegram/Sources/LoomTelegram/Resources/contracts.json) and prelude components. Use semantic roles such as `Label(text: title, role: .headline)`. Keep drawing primitives, engine controls and visual modifiers inside the shared components, including when porting Swift or iOS UI. Never branch on the skin or restyle a contract at its call site.
- **Extend the contract when a visual is missing.** Reuse a role first. If a platform needs a distinct visual, add its implementation to the matching [family](packages/LoomTelegram/Sources/LoomTelegram/Resources/families/) and register its signature, sample, events, IDs, accessibility roles and protection in `contracts.json` in the same change. Include the [desktop-base implementation](skins/desktop-base/components/) and check every skin you touch with `python3 -B skins/pack.py skins/<skin> --check`: it runs the app's own skin validation (`tools/loom/loom skin-check`), so a token, presentation, theme key or icon the app would refuse fails there with the app's message. The build packs skins, never commit `.tgskin` archives. Keep native input in a prelude host slot. Follow the [skin architecture](docs/loom/skins/architecture.md) for compatibility and protected screens.
- **Desktop skin fixes are compared with Telegram Desktop.** A change to `skins/tdesktop` states in its commit message the difference from Telegram Desktop that it removes. Its pull request shows screenshots of Telegram Desktop, ours before and ours after, and lists what now matches and what still differs on purpose ([skins/tdesktop/README.md](skins/tdesktop/README.md)).
- **Check contract coverage before committing.** Run `python3 -B tools/lint-skin-coverage --ci` and `python3 -B tools/lint-skin-branches --ci`. Fix new raw uses even when the lint only warns. Never raise the baseline to pass. For shared contract or skin changes also run `tools/skins/verify` across all skins. Preserve day and night snapshots during migrations and investigate differences before changing any reference images.
- **UI taste is written down.** Before any UI work (a screen, a redesign, a mockup, a visual fix or an animation), read [docs/loom/design/guidelines.md](docs/loom/design/guidelines.md), build from its [snippets](docs/loom/design/snippets.md), and run its self-review checklist on day and night shots before showing the result to anyone.
- **Loom markup changes take seconds.** Edit the checkout `.loom`; the running Debug app re-renders it live. Look at the result right away with `tools/tgdev/tgdev screens` and `tools/tgdev/tgdev shot --window <id> -o <file>.png` in an isolated Debug app (`TG_ISOLATED_PROFILE=<name>`), or verify with package snapshot tests, fix what the picture shows, and commit. No app build, relaunch, tests or `loom check` for a markup-only change (CI compiles every screen). **Live first, always:** any visible change that can be made in `.loom` is made live in the running app before anything else. Rebuild and relaunch only for Swift changes, and build those in the background while the markup keeps iterating live; never relaunch for markup. New English strings reload live too; run `python3 -B tools/l10n gen` (2 s). Skin components and tokens reload live too: keep `python3 -B skins/pack.py skins/<skin> --watch` running while you edit them. Only a new contract signature, a changed skin parent or Swift needs one incremental build, started in the background. Run `pack.py --check` and the skin lints once, before the commit, never on each iteration. Commit an owner-reported fix straight to `beta` as soon as it is seen working; don't queue it behind a batch ([START_HERE §4](docs/START_HERE.md#4-fixing-a-ui-bug)).
- **No product views in the Loom engine (owner rule, 2026-12-23).** The engine keeps only generic drawing primitives; a product visual (a waveform, a story ring, a progress ring, a chart) is a prelude component built from them, and Loom's `Tests/Fixtures/element-kinds.json` ratchet fails on any new element kind.
- **Loom is a submodule.** Run `git submodule update --init -- packages/Loom` before building. Commit engine changes inside `packages/Loom`, push them to `TelegramMessenger/Loom`, then stage and commit the new gitlink in Telegram with `git add -- packages/Loom`.
- **Dictator is a submodule at `tools/agent-harness`.** Run `git submodule update --init --recursive -- tools/agent-harness` before building it (agent-desktop is its own submodule). Commit inside `tools/agent-harness`, push to `main` of `TelegramMessenger/Dictator`, then stage and commit the gitlink with `git add -- tools/agent-harness`. Files Telegram generates into Dictator (`assistant-guide`, the duck rig) take the same path. The agent bridge Telegram links, `LocalAgent` and `AgentAccessibility`, lives in Dictator's `Packages/`, so Telegram builds need the submodule; its strings stay in `Localizable.strings`, and `tools/l10n gen` writes its `Strings+<Target>.swift` into the submodule.
- **No new NSView uses.** Swift app and package sources, including LoomAppKit, may only reduce existing NSView usage. Put new UI in Loom. Do not add NSView references, aliases, signatures, subclasses or constructors, including indirect subclasses. `tools/lint-native-ui --ci --base <revision>` compares with Git, independently of the native allowlist and baseline.
- **Platform services go through `PlatformServices` (owner rule, 2026-12-18: so the app can be ported).** Call `Platform.current` (`.workspace`, `.accessibility`, `.pasteboard`, `.screens`, `.cursor`, `.haptics`, `.sounds`, `.notifications`, `.filePanels`, `.sharing`, `.application`, `.input`), never NSWorkspace, NSPasteboard, NSScreen, NSCursor, NSHapticFeedbackManager, NSSound, UserNotifications, NSOpenPanel/NSSavePanel, NSSharingService, NSApp activation and lifecycle or NSEvent state reads; only `PlatformMac` calls them. LoomAppKit keeps native window callbacks and uses the same [platform services](docs/ARCHITECTURE.md#platform-services). A missing service gets a protocol in `PlatformServices` and its AppKit implementation in `PlatformMac`. `python3 -B tools/lint-platform --ci` fails on new calls, and its baseline only shrinks.
- **Packages are portable (owner rule, 2026-12-21).** No new AppKit, UIKit, Metal, MetalPerformanceShaders, Accelerate, Vision or other Apple UI, media, GPU and device framework imports outside the platform layers, and no new CoreGraphics, CoreText, QuartzCore or CoreImage imports or drawing types: draw in Loom. `python3 -B tools/lint-portable --ci` enforces it per file. A Metal, MetalPerformanceShaders, Accelerate or Vision import that is device-bound by design (call video, the document OCR service, a scene effect) gets a path entry with a reason in `tools/lint-portable.allow.json`; the allowlist is subtracted before the baseline and never recorded in it, and `--allowed` lists it. `python3 -B tools/lint-linux --ci` compiles the modules listed in its baseline for Linux, and that list only grows ([HOW_TO](docs/HOW_TO.md#compile-the-packages-for-linux)).
- **Legacy UI may be improved.** Speed, memory, flicker and bug fixes in the remaining legacy views, controllers and row items are allowed (owner decision, 2026-12-12). Back each change with a test or a measurement. Build new screens in Loom, not in legacy UI.
- **Unsafe code only where it is provably safe and parses nothing (owner rule, 2026-12-23).** By default use `Array`, `Data`, `Span`/`MutableSpan` (gated with `#available`) and plain indexing. `Unsafe*Pointer`/`Unsafe*BufferPointer`, `withUnsafe*`, `withUnsafeTemporaryAllocation`, `unsafeBitCast`, `unsafeDowncast`, `Unmanaged`, `assumingMemoryBound`/`bindMemory`/`withMemoryRebound` and `loadUnaligned`/`copyMemory` are allowed only in platform code that handles data the app produced itself, such as a vImage blur of already-decoded pixels in PlatformMac, and only when the pull request shows that: buffer sizes come from validated dimensions with overflow checked, every allocation is freed exactly once on every path, no pointer escapes its scope, and no untrusted byte is read through a raw pointer. They stay banned, with no exception, in anything that parses data (network, files, media, documents, plugins: that goes to the XPC services), in the Loom VM and document execution paths, and in tools; `@exclusivity(unchecked)`, `-enforce-exclusivity=unchecked` and `nonisolated(unsafe)` stay banned everywhere. Existing unsafe code is still being removed (`docs/loom/engine/unsafe.md`). A pull request that adds unsafe code outside these limits is rejected or reverted.
- **No comments in code** except task markers such as `//TODOLANG` (a string that needs localization) and `//TODOLOOM(<id>)`. Use clear names instead.
- **The deployment target is macOS 10.13.** CI archives the app and verifies that its x86_64 slice loads on 10.13. Local builds pass `MACOSX_DEPLOYMENT_TARGET=12.0` only because Xcode 27 refuses lower targets, so a green local build doesn't prove availability. Gate newer APIs with `#available` and a fallback. Never "fix" a deprecation warning by switching to a newer API.
- **Untrusted bytes are parsed only in XPC helper services** (`Telegram-Mac/<Name>Service`, clients in `packages/<Name>XPC`). That covers images, media, documents, Lottie, widgets and plugin assets. The app accepts only bounded, validated results ([START_HERE §10](docs/START_HERE.md#10-untrusted-data-and-xpc-services)).
- **Strings:** `Telegram-Mac/en.lproj/Localizable.strings` is UTF-16, so never append UTF-8 to it. After adding a key or changing the keys a target uses, run `python3 -B tools/l10n gen` and commit the generated `Strings+<Target>.swift`. CI fails on stale output.
- **Performance and memory:** one Core Animation commit per frame, no CPU drawing in a commit, native images decoded off the main thread, Release measurements before any speed claim. Normal use stays under about 100 MB footprint ([START_HERE §8](docs/START_HERE.md#8-performance-rules)).
- **Build light:** run package tests first, and at most one Debug app build at a time. Command-line `xcodebuild` needs `-skipPackagePluginValidation`. Never run the app on the owner's profile: always set `TG_ISOLATED_PROFILE=<name>`.
- **Commits:** author `tmacos` with an empty email, Dubai time (`TZ=Asia/Dubai git -c user.name=tmacos -c user.email= commit`). No `Co-Authored-By` or "Generated with" lines. Stage explicit paths. Never commit `.loomb` files, symlinks in place of submodule gitlinks, or pin moves you didn't intend ([START_HERE §9](docs/START_HERE.md#9-common-bugs-and-how-to-avoid-them)).
- **Clean up after yourself (owner rule, 2026-12-13).** Junk and stale branches pile up fast on every machine, and the shared ones run out of disk. When a task ends, on every machine it ran on, delete what it left behind:
  - worktrees;
  - DerivedData and package build folders;
  - proof, lab and scratch folders: keep only the report and the few images it cites;
  - temporary schemes and test files.

  Delete branches as soon as they are merged into `beta`, both local and remote: `git branch -d`, and `git push origin --delete` for a remote. Never delete unmerged work or someone else's running worktree.


## Where to look
Read [docs/START_HERE.md](docs/START_HERE.md) before your first task. Loom work is coordinated in `../loom-ui-refactoring`, which holds the claims, test cache and push queue. Its `AGENTS.md` is the protocol.

| Task | Read |
|---|---|
| **Start here for any question** | `tools/tgdocs/tgdocs search "<words>"` (every doc, module card and recipe), `how "<task>"` (recipes), `module <Name>` (any package: purpose, deps, screens, hooks, tests), `where "<text, key, screen id, lib.fn, Type>"` (the code behind it); offline, cached, `--json` |
| Port a feature, screen, animation or logic from telegram-ios | `tgdocs ios "<feature, iOS key or type>"` (iOS files, strings mapped to ours, macOS counterparts), [PORTING_FROM_IOS.md](docs/PORTING_FROM_IOS.md) |
| Check a change before committing | `tools/tgcheck --changed` (typecheck touched targets and the app in seconds; `--flavour release` for `#if !DEBUG`/`APP_STORE` code), `tools/tgprecommit` (pre-commit checks and the tests to run); tgdocs as MCP tools via `.mcp.json` ([HOW_TO](docs/HOW_TO.md#check-a-change-before-committing)) |
| Loom language and engine docs only | `loom docs search "<english words>"`; `loom docs <id>` prints one section (8 KB pages) |
| Find the code behind something on the display (a string, a screenshot) | [START_HERE §3](docs/START_HERE.md#3-finding-the-screen-behind-something-on-the-display) |
| Fix a UI bug: live reload, markup or engine | [START_HERE §4](docs/START_HERE.md#4-fixing-a-ui-bug), [tools/live-reload.md](docs/loom/tools/live-reload.md); Claude: `/loom-ui` |
| Create a screen, modal or panel; add a library function | [START_HERE §5](docs/START_HERE.md#5-creating-a-new-screen), [screens/cheatsheet.md](docs/loom/screens/cheatsheet.md), `loom docs start` ([language docs](packages/Loom/Sources/LoomCompiler/Docs/start.md)), [telegram-language-notes.md](docs/loom/telegram-language-notes.md) |
| Chat history and message bubbles | [START_HERE §2](docs/START_HERE.md#2-chat-history-and-message-bubbles) |
| Tests: which ones a change needs (none for markup), flow tests, package snapshot tests | [START_HERE §7](docs/START_HERE.md#7-testing) |
| Measure or improve performance | [START_HERE §8](docs/START_HERE.md#8-performance-rules), [engine/performance.md](docs/loom/engine/performance.md), [engine/optimization-backlog.md](docs/loom/engine/optimization-backlog.md) |
| Bugs agents keep making | [START_HERE §9](docs/START_HERE.md#9-common-bugs-and-how-to-avoid-them) |
| Layers, hubs, dependency rules, where new code goes | [ARCHITECTURE.md](docs/ARCHITECTURE.md) |
| Fix a crash from a crash report (symbols, dSYMs) | [CRASH_REPORTS.md](docs/CRASH_REPORTS.md) |
| Land a change | [START_HERE §11](docs/START_HERE.md#11-landing) |
| See and drive the running Debug app (open, screenshot, element tree, click and type) | [tools/dev-inspector.md](docs/loom/tools/dev-inspector.md) |
| Drive Loom Developer projects from Claude Code, Codex, or the CLI | [tools/loom-dev-mcp.md](docs/loom/tools/loom-dev-mcp.md) |
| Show a design mockup in the Debug app | [tools/mockups.md](docs/loom/tools/mockups.md) |
| Design new or changed UI (layout, motion, glass, empty states, colors, spacing) | [design/guidelines.md](docs/loom/design/guidelines.md) first (good vs bad, anti-patterns, checklist) and [design/snippets.md](docs/loom/design/snippets.md), then `loom docs design` (measured tokens and components) and [design/README.md](docs/loom/design/README.md) |
| Strings and the generated accessors | [swift/LocalizationArchitecture.md](docs/swift/LocalizationArchitecture.md) |
| Add, remove or break a package dependency | [HOW_TO](docs/HOW_TO.md#add-remove-or-break-a-dependency), `python3 -B tools/lint-deps` |
| Subscriptions, caches, observers, timers, leaks | [swift/MemoryAndLifetimes.md](docs/swift/MemoryAndLifetimes.md) |
| UI state with SwiftSignalKit | [swift/StateWithSignals.md](docs/swift/StateWithSignals.md) |
| A lifecycle: start/stop, request/response, retry, timers, calls, recording, playback, payments | [STATE_MACHINES.md](docs/STATE_MACHINES.md) |
| Untrusted parsing and the XPC services | [START_HERE §10](docs/START_HERE.md#10-untrusted-data-and-xpc-services) |
| HLS (adaptive) video playback | [packages/HLSPlayback/README.md](packages/HLSPlayback/README.md) |
| Everything about Loom (engine, tools, plugins) | [docs/loom/README.md](docs/loom/README.md) |
| Ship a beta | [SHIPPING_BETA.md](docs/SHIPPING_BETA.md) |
| Translate the `macos` language pack (reuse iOS, Claude farm, platform API) | [tools/translations/README.md](tools/translations/README.md) |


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
- **tools/** - The `loom` CLI, `tgdev`, `l10n`, `tgdocs`
- **docs/** - Guides, not part of any target

### Main modules
These are the modules you will touch most. Find anything else with `grep -rn "func NameController" packages`.

| Module | Use it for |
|---|---|
| `Loom` | The engine: `LoomCore` (values, bytecode, runtime, layout), `LoomCompiler` (the language), `LoomUI` (`LoomView`, renderer), `LoomTools`, `Loom2D`, `Loom3D`, `LoomAudio` |
| `LoomTelegram` | `prelude.loom` (Telegram components), `Resources/TelegramLibraries.json` (library declarations), `LoomScreensPlugin` (compiles `Loom/` folders; `.loomb` is a build product) |
| `InputDataUI` | Loom screen hosts and their infrastructure, including `LoomScreens.make`/`open`, `LoomScreenRegistry`, `LoomScreenController`, `LoomModalController`, `LoomEmbeddedScreen`, the modal presenter (`Modal`, `ModalViewController`, `modal.chrome.loom`), and popovers (`LoomPopovers`, `Popover`) |
| `FeatureNavigation` | Shared feature contracts (navigation, file panels, hidden chats, peer avatars, scene effects, Lottie render hooks), imported by their callers and installers |
| `LoomAppKit` | `Window`, keyboard shortcuts and SwiftSignalKit bridges over `LoomUI`'s `LoomScreenHost` and `LoomNavigationHost`. A `LoomView` renders `navigation.bar` directly. InputDataUI binds tabs to `LoomSections`. |
| `TelegramContext` | `AccountContextProtocol`; packages take `any AccountContextProtocol` |
| `Localization` | The lookup runtime behind the per-target `L` accessors that `tools/l10n gen` writes |
| `TelegramTheme` | The `theme` global, `TelegramPresentationTheme`, `deliverOnPrepareQueue` |
| `ColorPalette`, `TelegramIconsTheme` | Palette colors and `theme.icons` |
| `InAppSettings` | App preferences stored in Postbox, `FastSettings` |
| `TelegramUtils` | Telegram helpers shared by many features (formatting, peer status text, `bestWindow`) |
| `FoundationUtils`, `Strings`, `DateUtils`, `ObjcUtils` | Pure helpers with no Telegram UI |
| `TelegramMedia`, `TelegramMediaResources` | Players, media fetching and saving, media resources |
| `ImageDecodeXPC`, `MediaDecodeXPC`, `DocumentXPC`, `TelegramXPC`, `WidgetRenderXPC`, ... | Clients of the XPC helper services |
| `AlertsUI`, `AvatarUI`, `ShortPeerRow`, `SelectPeersUI`, `InputView`, `InlineStickerLayer` | Alerts, avatars, peer rows, peer pickers, text input, inline custom emoji |
| `ChatModeTypes`, `ChatHistoryModel` | Chat and message model shared by several screens |
| `ChatUI`, `ChatListUI`, `SettingsUI`, `PeerInfoUI` | The big screens: chat, chat list, settings, peer info |
| `PremiumUI`, `StarsUI`, `StoriesUI`, `CallsUI`, `GalleryUI`, `WalletUI`, ... | One `*UI` package per feature |

### Adding a feature
- Add the screen to the package it belongs to. Create a new package only for a standalone multi-file feature: copy `packages/PremiumUI/Package.swift`, add the package to the `Packages` group and link it to the `Telegram` target
- **Package size:** every package adds about 0.2 s to every Debug build, even a no-op one, and 6 to 9 CPU-seconds to a clean Release build, which keeps all cores busy. A package under 3,000 lines of Swift and Loom fails `lint-deps` (`small_package`) unless `"<Package> -> small package": "<reason>"` is in `tools/lint-deps.allow.json`; put small code in the package that uses it. Split a package only when `tools/build-speed/measure.py` and a clean Release build show it is faster; splitting into many packages made every build slower (owner decision, 2026-12-11)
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
- Hubs (`TelegramTheme`, `TelegramContext`, `Localization`, `TelegramUtils`, `InAppSettings`, `InputDataUI`, `SharedCore`) take no feature dependencies. A hub API change recompiles about 90 packages
- A package that needs SharedCore members depends on `SharedCore` and imports its members (LoomAppKit, TelegramCore, Postbox, SwiftSignalKit, ...) through it, never declaring a member directly
- Foundation packages (`FoundationUtils`, `Strings`, `DateUtils`, `ObjcUtils`) and `*XPC` packages pull in no UI, `*Share` products are for the share extension only, and packages form no cycles
- `--update-baseline` only shrinks the debt. Recording new debt (`--accept-new`) needs the owner's review

### Moving code into packages
- Packages enforce runtime exclusivity (the app has it off), so `inout` access conflicts can trap after a move
- `BETA`/`STABLE`/`ALPHA`/`APP_STORE` are false in packages in Xcode UI builds; only `buildbox/build-mac.sh` sets them
- App extensions such as `Peer.isForum` and `Peer.displayLetters` shadow TelegramCore members; in a package, call them through hooks


## Shipping a beta
A beta starts when `beta` is pushed to `origin`. Follow [docs/SHIPPING_BETA.md](docs/SHIPPING_BETA.md) step by step: bump the build number with a `Changelog:` when Telegram changes. Before pushing, show the user the notes from `python3 -I buildbox/beta-notes.py .`, and push only after the user confirms them. A push that only edits existing `.loom` screens, without a bump, ships them as a Loom update instead of an app build ([SHIPPING_BETA.md](docs/SHIPPING_BETA.md#screen-fixes-without-an-app-build)).
