# Architecture map

The layers of Telegram for macOS, what each may depend on, and where new code goes. The numbers change; `tools/tgdocs/tgdocs modules --hubs` prints every module with how many packages depend on it, and `tgdocs module <Name>` prints one module's dependencies, dependents, screens, hooks and tests. [START_HERE §1](START_HERE.md#1-architecture) explains the Loom pipeline itself.

## Layers

From the bottom up. A layer may depend only on layers below it.

| Layer | Modules | Rule |
|---|---|---|
| Core (read-only) | `submodules/telegram-ios`: TelegramCore, Postbox, SwiftSignalKit, MtProtoKit, TelegramApi; native libraries in `core-xprojects/` | Never edited here; changes go to telegram-ios. |
| Engine | `packages/Loom` (submodule `TelegramMessenger/Loom`): LoomCore, LoomCompiler, LoomUI, LoomTools, Loom2D, Loom3D, LoomAudio | Knows nothing about Telegram; Telegram specifics go through the host profile. |
| Foundation helpers | `FoundationUtils`, `Strings`, `DateUtils`, `ObjcUtils`, `GZIP`, `RingBuffer`, `KeyboardKey`, … (no dependencies in `packages/`) | Pure code, no Telegram UI. |
| Shared core | `SharedCore` (one dynamic framework that links TGUIKit, ColorPalette, Localization, InAppSettings, the image decode client, the helpers and TelegramCore and Postbox, so they load once), `TGUIKit` (legacy views, frozen) | Packages that need Loom and TGUIKit depend on `SharedCore`, not on its members (`tools/lint-deps`). |
| Hubs | `TelegramContext` (`AccountContextProtocol`, `AppAction`), `TelegramTheme`, `TelegramUtils`, `InAppSettings`, `Localization`, `InputDataUI` (Loom screen hosts), `LoomTelegram` (prelude, library declarations, the screen build plugin) | Feature code stays out: a hub change recompiles most packages. |
| Shared feature contracts | `FeatureNavigation`, `FilePanelHooks`, `HiddenChatHooks`, `PeerAvatarHooks`, `SceneEffectHooks` | Callers and installers import the contract they use. These packages depend on shared infrastructure and leave feature implementations to their installers. |
| Shared feature code | Models (`ChatModeTypes`, `ChatHistoryModel`, `MessageUtils`, `MessageTextUtils`), shared UI (`AlertsUI`, `AvatarUI`, `ShortPeerRow`, `SelectPeersUI`, `InputView`, `InlineStickerLayer`), media (`TelegramMedia`, `TelegramMediaUtils`), XPC clients (`ImageDecodeXPC`, `MediaDecodeXPC`, `DocumentXPC`, …) | Reusable by several screens; no screen of its own unless it is a shared picker or alert. |
| Screen packages | One `*UI` package per feature (`ChatUI`, `ChatListUI`, `SettingsUI`, `PeerInfoUI`, `StarsUI`, `WalletUI`, …): `.loom` documents in `Loom/`, per-screen `*LoomLibrary.swift`, `*Hooks` | A screen package never depends on another screen package (the existing edges are debt). Other features' screens open by id. |
| App target | `Telegram-Mac/`: `app/` (launch), `account/` (the concrete `AccountContext`), `packages-integration/hooks/` (hook installers, `AppActionsInstall.swift`, `LoomUIInstall.swift`), the XPC services (`<Name>Service/`), strings | The only place that sees every package. Keep it thin: it wires, it doesn't implement features. |
| Tools | `tools/`: labs (`screen-lab`, `loom-bench`, `component-lab`, `loom-lab`, `perflab/*`), `loom`, `tgdev`, `l10n`, `tgdocs`; Dictator in `tools/agent-harness` (submodule) | Labs link packages directly; they never ship. |

## Where code goes

| You are adding | Put it in |
|---|---|
| A screen, modal, panel or row layout | A `.loom` document in the feature package's `Loom/` folder ([HOW_TO](HOW_TO.md#add-a-screen-modal-or-panel)) |
| Data or actions a document needs | A library function: declaration in `LoomTelegram/Resources/TelegramLibraries.json`, implementation in the package's `<Feature>LoomLibrary.swift` (per screen) or `LoomUIInstall.swift` (app-wide `ui`, `navigate`, `account`) |
| A call into app-only code (`AccountContext`, app singletons, another feature) | A `<Name>Hooks` struct in its caller's package or the shared package for that contract. Install app implementations from `Telegram-Mac/packages-integration/hooks/`. Typed navigation actions live in `FeatureNavigation`. [HOW_TO](HOW_TO.md#reach-app-only-code-from-a-package-hooks-and-app-actions) |
| Opening another feature's screen | `LoomScreens.open(id)`, `navigate.*` in a document, or a hook or typed action in `FeatureNavigation` |
| Parsing bytes from outside | An XPC service and its client package ([START_HERE §10](START_HERE.md#10-untrusted-data-and-xpc-services)) |
| A string | `Telegram-Mac/en.lproj/Localizable.strings` (UTF-16), then `tools/l10n gen` |
| A preference | `FastSettings` for this Mac, the account's preferences in `InAppSettings` for synced values |
| A helper several features use | The lowest layer that has what it needs; a hub only when most packages need it |
| Engine behaviour (layout, rendering, the language) | `packages/Loom`, committed in the submodule ([HOW_TO](HOW_TO.md#change-the-loom-engine)) |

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

- **Launch:** `Telegram-Mac/app/main.swift` installs every hook set, the Loom context and the screen registrations (`installLoomScreens()` calls each package's `<Feature>LoomScreens.register()`), then `AppDelegate` starts the account.
- **A screen:** `LoomScreens.make` or a registration builds a `LoomScreenController` / `LoomModalController` around a `LoomView`; the document's library functions call into the package's Swift, which reaches the app through hooks.
- **Big screens** have custom hosts: `ChatListLoomBody` (chat list), `ChatLoomHistoryListHost` (chat history), `LoomNavigationView`, `LoomModalView`, `LoomSplitView`.
- **Untrusted input** never reaches the app process unparsed: the XPC services return bounded, validated results.
