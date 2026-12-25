# Architecture map

The layers of Telegram for macOS, what each may depend on, and where new code goes. The numbers change; `tools/tgdocs/tgdocs modules --hubs` prints every module with how many packages depend on it, and `tgdocs module <Name>` prints one module's dependencies, dependents, screens, hooks and tests. [START_HERE §1](START_HERE.md#1-architecture) explains the Loom pipeline itself.

## Layers

From the bottom up. A layer may depend only on layers below it.

| Layer | Modules | Rule |
|---|---|---|
| Core (read-only) | `submodules/telegram-ios`: TelegramCore, Postbox, SwiftSignalKit, MTProtoRustEngine, TelegramApi; native libraries in `core-xprojects/` | Never edited here; changes go to telegram-ios. |
| Engine | `packages/Loom` (submodule `TelegramMessenger/Loom`): LoomCore, LoomCompiler, LoomUI, LoomTools, Loom2D, Loom3D, LoomAudio | Knows nothing about Telegram; Telegram specifics go through the host profile. |
| Foundation helpers | `FoundationUtils`, `Strings`, `DateUtils`, `ObjcUtils`, `GZIP`, `KeyboardKey`, `PlatformServices`, … (no dependencies in `packages/`) | Pure code, no Telegram UI. |
| Shared core | `SharedCore` (one dynamic framework that links LoomAppKit, PlatformMac, PlatformServices, ColorPalette, Localization, InAppSettings, the image decode client, the helpers and TelegramCore and Postbox, so they load once) | Packages that need these members depend on `SharedCore`, not on its members (`tools/lint-deps`). |
| Hubs | `TelegramContext` (`AccountContextProtocol`, `AppAction`), `TelegramTheme`, `TelegramUtils`, `InAppSettings`, `Localization`, `InputDataUI` (Loom screen hosts), `LoomTelegram` (prelude, library declarations, the screen build plugin) | Feature code stays out: a hub change recompiles most packages. |
| Shared feature contracts | `FeatureNavigation` | Callers and installers import the shared contracts (navigation, file panels, hidden chats, peer avatars, scene effects, Lottie render hooks). Depends on shared infrastructure and leaves feature implementations to installers. |
| Shared feature code | Models (`ChatModeTypes`, `ChatHistoryModel`), shared UI (`AlertsUI`, `AvatarUI`, `ShortPeerRow`, `SelectPeersUI`, `InputView`, `InlineStickerLayer`), media (`TelegramMedia`, `TelegramMediaImages`), XPC clients (`ImageDecodeXPC`, `MediaDecodeXPC`, `DocumentXPC`, …) | Reusable by several screens; no screen of its own unless it is a shared picker or alert. |
| Screen packages | One `*UI` package per feature (`ChatUI`, `ChatListUI`, `SettingsUI`, `PeerInfoUI`, `StarsUI`, `WalletUI`, …): `.loom` documents in `Loom/`, per-screen `*LoomLibrary.swift`, `*Hooks` | A screen package never depends on another screen package (the existing edges are debt). Other features' screens open by id. |
| App wiring | [`packages/AppWiring`](../packages/AppWiring): the installers that connect the packages with each other and with the account, the theme of the documents, the app data and the functions of `ui.*`, `navigate.*` and `account.*` | The Mac app and `TelegramHost` link it, no package does. An installer moves in from the app target when every package it names compiles for Linux; what a platform has of its own comes in as a value or a closure. |
| App target | `Telegram-Mac/`: `app/` (launch), `account/` (the concrete `AccountContext`), `packages-integration/hooks/` (the hook installers that still wait for a package, `AppActionsInstall.swift`, `LoomUIInstall.swift`), the XPC services (`<Name>Service/`), strings | The only place that sees every package. Keep it thin: it wires, it doesn't implement features. |
| App off the Mac | [`packages/TelegramHost`](../packages/TelegramHost/README.md): `TelegramStart` is the start code of Linux and Windows, with one thin start file for each platform | Installs the same packages and documents as the app target. A screen opens by its id; never a second version of it. |
| Tools | `tools/`: `loom`, `tgdev`, `l10n`, `tgdocs`; Dictator in `tools/agent-harness` (submodule) | Developer tooling; never ships inside Telegram.app. |

## Where code goes

| You are adding | Put it in |
|---|---|
| A screen, modal, panel or row layout | A `.loom` document in the feature package's `Loom/` folder ([HOW_TO](HOW_TO.md#add-a-screen-modal-or-panel)) |
| Data or actions a document needs | A library function: declaration in `LoomTelegram/Resources/TelegramLibraries.json`, implementation in the package's `<Feature>LoomLibrary.swift` (per screen) or `LoomUIInstall.swift` (app-wide `ui`, `navigate`, `account`) |
| A call into app-only code (`AccountContext`, app singletons, another feature) | A `<Name>Hooks` struct in its caller's package or the shared package for that contract. Install app implementations from `Telegram-Mac/packages-integration/hooks/`. Typed navigation actions live in `FeatureNavigation`. [HOW_TO](HOW_TO.md#reach-app-only-code-from-a-package-hooks-and-app-actions) |
| Opening another feature's screen | `LoomScreens.open(id)`, `navigate.*` in a document, or a hook or typed action in `FeatureNavigation` |
| Parsing bytes from outside | An XPC service and its client package ([START_HERE §10](START_HERE.md#10-untrusted-data-and-xpc-services)) |
| A platform call | Use the [platform services](#platform-services) on `Platform.current`. Add missing capabilities to `PlatformServices` and implement them in `PlatformMac`. |
| Something the Mac already has, for Linux or Windows | The same file, made portable. Split off only the step that differs; never a second class |
| A string | `Telegram-Mac/en.lproj/Localizable.strings` (UTF-16), then `tools/l10n gen` |
| A preference | `FastSettings` for this Mac, the account's preferences in `InAppSettings` for synced values |
| A helper several features use | The lowest layer that has what it needs; a hub only when most packages need it |
| Engine behaviour (layout, rendering, the language) | `packages/Loom`, committed in the submodule ([HOW_TO](HOW_TO.md#change-the-loom-engine)) |

## Platform services

`PlatformServices` defines the AppKit-free protocols and the headless implementation. It builds on Linux with Foundation alone: images, colors and display profiles cross it as `PlatformImage`, `PlatformColor` and `PlatformColorSpace`, and `PlatformMac` converts them (`.cgImage`, `.cgColor`, `.cgColorSpace`). `LoomAppKit` re-exports `PlatformServices` through `SharedCore`. Standalone libraries and XPC clients can depend directly on `PlatformServices`. Telegram and standalone macOS hosts install `MacPlatform` at startup. macOS processes that link the provider can also discover it on first access. Other platforms call `Platform.install`. A Linux host calls `LinuxServices.install` (`packages/LinuxServices`) once, before `LinuxPlatform.install` (after it, the call leaves that platform alone and returns `false`): it starts the isolated helpers and puts the installed fonts under `Platform.current`, and the geocoder, sharing, glass and capture protection when the start file hands over an endpoint or a host. A Windows host calls `WindowsServices.install` (`packages/WindowsServices`) once, before the window opens: it starts the isolated helpers, puts the installed fonts under `Platform.current` and takes the input of the start file, and `WindowsPlatform.install` builds on them. A process without a provider gets headless services, including in-memory pasteboards.

- Use `Platform.current.workspace` for URLs, Finder and running applications, and for sleep, session and screen lock events. Use `.application` for activation, lifecycle, icons, dock state and appearance. Keep native window lookups and responder callbacks at the window boundary.
- Use `PlatformWindowWatch` to follow the focus, occlusion, minimization and close of one window. Read its `state` and keep playback, decode and read tracking decisions in the feature. Rebind it when the view changes windows and pass `nil` to detach. Tests install `Platform.headless(windows:)` and drive `HeadlessWindows`. On Linux and Windows a window of the app is a `PlatformTrackedWindow`: it calls `.application.track` when it comes to the front, changes or closes, and `DesktopApplication` answers for it.
- On Windows `WindowsServices.install` starts `WindowsTimeZone`, so call it before anything reads the time. Foundation looks the time zone up by a name that Windows translates, and falls back to GMT where the display language isn't English.
- Use `.input` for current events, modifiers, mouse state, key characters and monitors, and for the permission to monitor input in other apps. Keep each monitor's `PlatformObservation` for its lifetime and cancel it when tracking ends. Native menu and drag callbacks can use `input.nativeEvent`.
- Use `.screens.screen(for: window.frame)` for display facts and `Window(contentRect:…, platformScreen:)` for placement. Use `.cursor`, `.haptics`, `.sounds` and `.accessibility` for system feedback.
- Use `.pasteboard` for the general clipboard. Convert a native editor or drag session's supplied board with `.platformPasteboard` and pass it through the entire operation. Keep file order and duplicates. Send image and document bytes to their XPC decoders.
- Use `.filePreviews` for the panel that previews a file. It is `nil` on a platform without one, so offer the file's folder there.
- Use `.isolatedService(helper)` to parse untrusted bytes in a sandboxed helper. Without a backend it fails closed ([START_HERE §10](START_HERE.md#10-untrusted-data-and-xpc-services)).
- Use `.searchIndex` for entries in the system search and for the results people open there. Send a changing list through `PlatformSearchPublisher`, which keeps hidden entries out.
- Use `.speech` for the system speech recognizer. A new task accepts audio before it starts, takes at most `audioLimit` seconds of it (`nil` means no limit) and reports why it ended. After `completed` or `silence` the feature may start another task, `stopped` and `failed` are final. Keep the choice of languages, restarts and the joined text in the feature.
- Use `Platform.textEditors` for native text: `makeEditor` for an editor and `makeFlow` for a text layout. LoomAppKit implements them with NSTextView and TextKit, a Loom document scrolls the editor, and InputView, InputTextView and RichTextEditorViews see only the protocols. Fonts and colors go into attributed strings as native values: use `PlatformColor.ink`, `PlatformParagraph.attribute` and `PlatformTextAttachment.attribute`, because the compiler can't catch a raw one. `PlatformTextEditing` is the part without native views: text, selection, composition and undo.
- Draw bitmaps in feature packages with `LoomPictureDrawing`, which describes the picture and lets LoomUI rasterize it. The isolated services and their clients don't link LoomUI: they scale, convert and copy decoded pictures with `CGImage.bytes(in:)`, `SurfaceBytes.draw` and `MacRaster.image` from `PlatformRasterMac`. The first two check every size and write only into `BoundedMemory`.
- Use `PlatformVideoSurface` to show decoded video without a native view. It takes a `PlatformVideoFrame`, I420 planes with their colour matrix, range and rotation, from any thread.
- Use `.webViews` for web pages. It is `nil` on a platform without an engine, so show the page's error there. [Web views](WEB_VIEWS.md) has the rules for features, for engines and the order of events.
- Use `.makePreviewMap` and `.makeMapView` for maps. PlatformMac shows MapKit. Elsewhere `DesktopMapView` keeps the camera, gestures, tiles and pins, and `MapSurface` in LoomSignalBridge shows them. The start file gives it tiles through `Platform.mapTiles`. Without them the map is an empty ground and asks no server.
- Use `.filePanels` and `.sharing` for system pickers. Use `.notifications` and its delegate for delivery, replies and activation.

`python3 -B tools/lint-platform --ci` checks app, share extension and package sources, including LoomAppKit. Only PlatformMac implements the services. Required AppKit callback types may appear in signatures. Calls in their bodies are checked. `tools/lint-platform --all` lists the sites. `python3 -B tools/lint-portable --ci` keeps AppKit, UIKit, Metal, MetalPerformanceShaders, Accelerate, Vision and the other Apple UI, media, GPU and device frameworks out of new package files; only PlatformMac, PlatformIOS and LoomAppKit are exempt, and its baseline only shrinks. A Metal, MetalPerformanceShaders, Accelerate or Vision import that is device-bound by design gets a path entry with a reason in [tools/lint-portable.allow.json](../tools/lint-portable.allow.json), which is subtracted before the baseline, never recorded in it, and listed by `--allowed`. It also counts CoreGraphics, CoreText, QuartzCore and CoreImage imports and drawing types (`CGContext`, `CTLine`, `CALayer`) per file; draw in Loom instead (`--all --package <Name>` lists them). Apple type names that arrive without an import, through LoomUI, LoomAppKit and PlatformMac re-exports (`CGImage`, `CGColor`, `IOSurface`, `NSView`, the LoomAppKit aliases), are counted per file too and only go down; use the portable values instead. Walk through one service with [Migrate a platform service call](HOW_TO.md#migrate-a-platform-service-call), from [PlatformApplication.swift](../packages/PlatformServices/Sources/PlatformServices/PlatformApplication.swift) to [MacInput.swift](../packages/PlatformMac/Sources/PlatformMac/MacInput.swift).

## Call engine

Calls reach tgcalls through two targets of `packages/TelegramCallsCore`, the same on every platform:

- `CCallEngine` is a C header over tgcalls' C++ `Instance`. Calls, cameras and video streams are integer ids that a registry looks up, so a stale id does nothing. The engine never hands a pointer to Swift: it calls one `wake(id)` function, and Swift reads the waiting events, frames or samples into its own buffers. `darwin/` holds the only Apple part, which takes the `CVPixelBuffer` out of a camera or hardware-decoded frame.
- `CallEngine` wraps it as `CallInstance`, `CallCamera`, `CallVideo` and `CallPicture`, without unsafe code. `CallPicture.platformFrame` is the frame for a `PlatformVideoSurface`.

`CallInstance.Audio.system` uses the audio devices of the platform through WebRTC. `.external` opens no device: push 48 kHz mono samples with `push(captured:)` and play what `pullPlayed(atMost:)` returns. `CallLoopbackTests` connects two instances this way in every engine version and listens for the other side's tone. A host that exits with `exit` calls `CallInstance.prepareToQuit()` first, because WebRTC's threads keep running after a call; the Mac app ends with `_exit` during one. `OngoingCallContext` in `CallSessions` adds the account, signaling, logs and statistics, and imports only modules that build for Linux and Windows.

Group calls, conferences and their broadcasts use the same two targets. `GroupCallInstance` is one connection to the media server: joining, speakers' levels, volume, requested video channels. A shared screen is a second one. `CallConference` holds the keys and blocks of a conference; the engine encrypts and decrypts with it in C++, so no frame passes through Swift. The engine also plays broadcasts, but it reads no part of one: `CallPart.read` (`CallParts` in `packages/CallsMediaIsolation`) sends each part to the sandboxed `CallPartsService`, which returns checked PCM of every speaker, or the encoded frames of a film for the same video decoders that calls use. `GroupCallMedia` in `CallSessions` loads the parts, runs `BroadcastListenerSession` and gives `GroupCallSession` its signals.

The package has three layers above the engine. `CallRules` holds the decisions and the values they work on, without the call engine: the steps, tones and key emoji of a call, the state of a group call, who speaks, push to talk. `CallSessions` holds the sessions, `OngoingCallContext` and `GroupCallSession`, and drives the engine by those rules. `TelegramCallsCore` adds devices, windows and views, and exports the other two. Off the Mac the package offers all three when `TELEGRAM_ENGINE` is set. It takes the call engine as a finished library there: `CCallEngine` is only the header, and a program or test links `call_engine` from the folder in `CLIENT_CALLS_LIBRARY`. Building the modules needs no library, and without the variable the manifest leaves out the tests that link it. Through `CallsCoreHooks` the app gives the window that picks a shared screen and the player of live streams, a `MediaPartsPlayer`. On the Mac that is `LiveMediaPartsPlayer` in `TelegramMedia`.

`GroupCallSession` (the call) and `GroupCallRoom` in `GroupCallScreenUI` (the data and actions of `calls.groupcall`) know nothing of the Mac. What differs between the systems comes in through `GroupCallPlatform` and overridden methods. In the Mac app, `PresentationGroupCall` adds video views and live streams (`GroupCallStreamPlayer`), and `GroupCallLoomSession` adds windows, captions, reactions and push to talk. The tests in `CCallEngineTests` connect members through a small media server of their own (`GroupServer.h`).

## Dependency rules

- Declare only the modules whose symbols you use; never add dependencies "just in case".
- No `*UI` package depends on another `*UI` package, except the hubs and the shared components in `SHARED_COMPONENTS` (`tools/lint_deps.py`); `lint-deps` enforces it as `ui_to_ui`.
- Keep feature code out of the hubs.
- `*Share` products are for the share extension only.
- Packages check exclusivity at run time and the app doesn't, so code moved into a package can trap on overlapping `inout` access.
- `BETA`, `STABLE`, `ALPHA` and `APP_STORE` are false in packages in Xcode UI builds; only `buildbox/build-mac.sh` sets them.
- Release builds compile packages with `-Osize`; hot-path packages are listed in `buildbox/swift-optimization.xcconfig` to stay at `-O`.
- App extensions such as `Peer.isForum` shadow TelegramCore members; in a package, call them through hooks.

## Runtime shape

- **Launch:** `Telegram-Mac/app/main.swift` installs every hook set, the Loom context and the packages' app actions and native slots (`installLoomScreens()`; screens need no registration), then `AppDelegate` starts the account.
- **A screen:** `LoomScreens.make` or a registration builds a `LoomScreenController` around a `LoomView`. For a modal, `LoomScreenModal` binds the screen to the engine’s `LoomDocumentModal`. Library functions reach the app through package hooks.
- **Big screens** have custom hosts: `ChatListLoomBody` (chat list), `ChatLoomHistoryListHost` (chat history), `LoomModalView`, `LoomSplit` (the split document `LoomPlans.split` with panes as `Media` slots).
- **Untrusted input** never reaches the app process unparsed: the XPC services return bounded, validated results.
