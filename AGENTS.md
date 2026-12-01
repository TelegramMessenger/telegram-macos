# AGENTS.md

This file provides guidance to coding agents working with code in this repository.


## Code Style

### Comments
- Do NOT add comments to code except for special markers like `//TODOLANG` (for strings that need localization) or similar task markers
- Code should be self-documenting through clear naming


## Useful Documents
Read the matching document before starting the task.

| Task | Document |
|---|---|
| Creating a new screen or controller | [docs/swift/TemplateController/README.md](docs/swift/TemplateController/README.md), template in [TemplateController.swift](docs/swift/TemplateController/TemplateController.swift) |
| HLS (adaptive) video playback | [packages/HLSPlayback/README.md](packages/HLSPlayback/README.md) |
| Subscriptions, polls, caches, observers, timers, finding leaks | [docs/swift/MemoryAndLifetimes.md](docs/swift/MemoryAndLifetimes.md) |
| Changing a lifecycle: start/stop, request/response, retry, timers, call/recording/playback/payment flows | [docs/STATE_MACHINES.md](docs/STATE_MACHINES.md) |


## Architecture Overview

### Project Structure
- **Telegram-Mac/** - Thin app target: launch and hook installation (`app/`), the concrete `AccountContext` (`account/`), hook installers and bridges (`packages-integration/`), strings (`en.lproj/Localizable.strings`)
- **packages/** - Swift Package Manager modules; almost every feature and UI lives here
- **packages/TGUIKit/** - UI Library
- **TelegramShare/** - Share extension
- **submodules/** - Core libraries and telegram-ios shared code (TelegramCore, Postbox, SSignalKit)
- **core-xprojects/** - Native framework build projects (OpenH264, FFmpeg, WebRTC, etc.)
- **docs/** - Guides and code templates, not part of any target

### Main Modules
Only the modules you will touch most. Find anything else with `grep -rn "func NameController" packages`.

| Module | Use it for |
|---|---|
| `TGUIKit` | Views, `TableView`, `ViewController`, modals, `Window` |
| `TelegramContext` | `AccountContextProtocol`; packages take `any AccountContextProtocol` |
| `Localization` | `strings()`, generated from `Telegram-Mac/en.lproj/Localizable.strings` by `tools/swiftgen.sh` |
| `TelegramTheme` | The `theme` global, `TelegramPresentationTheme`, `deliverOnPrepareQueue` |
| `ColorPalette`, `TelegramIconsTheme` | Palette colors and `theme.icons` |
| `InAppSettings` | App preferences stored in Postbox, `FastSettings` |
| `TelegramUtils` | Telegram helpers shared by many features (formatting, peer status text, `bestWindow`) |
| `FoundationUtils`, `Strings`, `DateUtils`, `ObjcUtils` | Pure helpers with no Telegram UI |
| `TelegramMedia`, `TelegramMediaUtils`, `TelegramMediaResources` | Players, media fetching and saving, media resources |
| `LocalAnimations` | Bundled Lottie animations |
| `InputDataUI` | `InputDataController` list and form screens, `FeatureNavigationHooks` |
| `GeneralRows` | `GeneralRowItem` and the common table rows |
| `AlertsUI` | `alert`, `verifyAlert` |
| `AvatarUI`, `ShortPeerRow`, `SelectPeersUI`, `InputView`, `InlineStickerLayer` | Avatars, peer rows, peer pickers, text input, inline custom emoji |
| `ChatModeTypes`, `ChatHistoryModel`, `MessageUtils`, `MessageTextUtils` | Chat and message model shared by several screens |
| `ChatUI`, `ChatListUI`, `SettingsUI`, `PeerInfoUI` | The big screens: chat, chat list, settings, peer info |
| `PremiumUI`, `StarsUI`, `StoriesUI`, `CallsUI`, `GalleryUI`, `WalletUI`, ... | One `*UI` package per feature screen |

### Adding a Feature
- Add the screen to the package it belongs to; create a new package only for a standalone multi-file feature, copying `packages/GroupsInCommonUI/Package.swift`, then add it to the `Packages` group and link it to the `Telegram` target
- Build screens by following [docs/swift/TemplateController](docs/swift/TemplateController/README.md)
- App-only code (`AccountContext`, app singletons) is reached through a `<Name>Hooks` struct in the package, installed from `Telegram-Mac/packages-integration/hooks/` and `app/main.swift`
- Other features' screens are opened through `FeatureNavigationHooks`, never imported
- Release builds compile Swift packages with `-Osize`; a package that runs on chat, chat list, media, call or other hot paths is listed in `buildbox/swift-optimization.xcconfig` to stay at `-O`

### Dependencies
- Declare only modules whose symbols you actually use; never add dependencies "just in case"
- No screen package may depend on another screen package; existing ones are debt
- Keep feature code out of hubs (`TGUIKit`, `TelegramTheme`, `TelegramContext`, `Localization`, `TelegramUtils`, `InAppSettings`, `GeneralRows`, `InputDataUI`); a hub API change recompiles ~90 packages
- `*Share` products are for the share extension only

### Moving Code into Packages
- Packages enforce runtime exclusivity (the app has it off), so `inout` access conflicts can trap after a move
- `BETA`/`STABLE`/`ALPHA`/`APP_STORE` are false in packages in Xcode UI builds; only `buildbox/build-mac.sh` sets them
- App extensions like `Peer.isForum` and `Peer.displayLetters` shadow TelegramCore members; in a package call them through hooks


## Shipping a Beta
A beta build starts when `beta` is pushed to `origin`. CI builds and publishes Telegram and Dictator separately, each only when something it is built from changed since its last successful publish (`buildbox/ship-gate.py`; the build machine records each publish in `~/telegram-ship-state`). Dictator is built from `tools/agent-harness`, the packages its `Package.swift` pulls in (TGUIKit and its dependencies), `third-party/agent-desktop`, the widget-sandbox docs and `buildbox/harness*`; Telegram from everything else except docs, root Markdown files, package `Tests/` and the labs in `tools/`. `python3 -I buildbox/ship-gate.py plan` shows what a push would build compared with `origin/beta`.
1. Commit all pending work on `beta`, including any submodule bumps (`submodules/telegram-ios` carries the Rust engine)
2. Merge the feature branches being shipped into `beta`, e.g. `git merge origin/sam/new-wallet`
3. When the push changes Telegram, bump the build number: run `sh tools/bump_build_number.sh` to increment `CURRENT_PROJECT_VERSION` in `Telegram-Mac/common.xcconfig`, commit as `Bump the build number to <N>`, and give that commit a `Changelog:` section listing what testers will notice (the beta's "what's new" in the update window). A push that changes only Dictator needs no bump, and a bump alone doesn't make Telegram build; CI stops a Telegram build within seconds when its number is already published. Any commit since the last published Telegram build may carry a `Changelog:`; the deploy (`buildbox/beta-notes.py`) joins them, groups items under optional headings (`New:`, `Improved:`, `Fixed:`) and falls back to the generic text when there is none:
   ```
   Bump the build number to 283505

   Changelog:
   New:
   - Widgets draw in their own sandboxed process
   Fixed:
   - Dictator updates when macOS ran it from a temporary copy
   ```
4. Before pushing, show the user the notes testers will see, exactly as the deploy builds them: `python3 -I buildbox/beta-notes.py .`, with `--since <commit>` when an earlier push skipped Telegram (the commit of the last Telegram build testers got; the beta job prints it as `ship-gate: telegram state`) (or say that there are none and the generic text will be used). Let the user add, remove or reword items, amend the bump commit's `Changelog:` to match, show the result again, and push only after the user confirms it.
5. `git push origin beta`

To build an app although nothing it is built from changed (a deploy-repo fix, a new toolchain on the build machine), put a `Deploy: telegram`, `Deploy: dictator` or `Deploy: all` line in any commit of the push; it holds until that app publishes. `Skip-Deploy: <apps>` on the pushed commit skips them for that push. For a single pipeline use `git push -o ci.variable=DEPLOY_APPS=dictator origin beta` (or `SKIP_APPS=telegram`), or the same variables in Run pipeline; they override the commit lines.
