# Finding code

Where to look for the code behind anything. `tools/tgdocs/tgdocs where "<thing>"` does most of this in one command (bounded output, under a second); the manual commands are below it for when you need more.

| You have | Run | You get |
|---|---|---|
| Visible text from a screenshot or bug report | `tgdocs where "Your Account is Frozen"` (or `loom find "<text>"`) | The string key, the `.loom` files that use it, the generated Swift accessor (`L.freezeAccount.title`) and its uses |
| A string key | `tgdocs where FreezeAccount.Title` | The same, starting from the key |
| A screen id | `tgdocs where passkeys.frozenaccount` | The `.loom` file, its fixtures, the registration and callers, the libraries it imports with their declarations and implementations, its flow tests |
| A Loom library or function | `tgdocs where aiTools` / `tgdocs where aiTools.setEnabled` | The declaration in `TelegramLibraries.json`, the Swift implementation, the documents that call it |
| A type, function or property | `tgdocs where ChatLoomHistoryListHost` | Its declarations (app, Loom engine, Dictator, telegram-ios when checked out), the owning module and the tests that mention it |
| A hook set or app action | `tgdocs where PasscodeCredentialHooks` / `tgdocs where chatList.crashReportCard` | The declaration and where `Telegram-Mac` installs or registers it |
| A `Media("prefix:…")` element | `tgdocs where chatsurface:` | The Swift factory that draws it and the documents that use it |
| A file and line from a stack | `tgdocs where packages/ChatUI/Sources/ChatUI/ChatController.swift:120` | The lines around it and the owning module |
| A package or target name | `tgdocs module ChatUI` / `tgdocs module LoomCore` | Purpose, dependencies, dependents, screens, libraries, hooks, entry points, tests and how to run them, labs |
| A topic | `tgdocs search "<words>"` | Ranked doc sections, module cards and recipes with paths and lines |
| An iOS feature, string key (`Conversation.Pin`, `strings.Conversation_Pin`) or type | `tgdocs ios "star gift upgrade"` / `tgdocs ios ChatMessageGiftBubbleContentNode` | The telegram-ios files, strings and guides, each iOS string mapped to our key, and the macOS screens, modules and types that match ([PORTING_FROM_IOS.md](PORTING_FROM_IOS.md)) |

## By hand

- **Text → key:** `iconv -f UTF-16 -t UTF-8 Telegram-Mac/en.lproj/Localizable.strings | grep -n '<text>'`. Keys built at run time or passed as host data don't grep as literals; search the key's prefix.
- **Key → uses:** `git grep -n '"<Key>"' -- '*.loom'`; Swift uses the generated accessor, so grep the key in `Strings+<Target>.swift` to find the accessor name, then grep `L.<group>.<name>` in that target.
- **Screen id → files:** the id is the file name: `git ls-files '*/<id>.loom'`. Registration: `git grep -n '"<id>"' -- '*.swift'`.
- **Library function:** `git grep -n '"<lib>.<fn>"'` finds the implementation; the declaration is in `packages/LoomTelegram/Sources/LoomTelegram/Resources/TelegramLibraries.json`.
- **Hooks:** `git grep -n 'struct <Name>Hooks'`; installers are in `Telegram-Mac/packages-integration/hooks/<Name>HooksInstall.swift`, app actions in `AppActionsInstall.swift`.
- **Engine code:** `git -C packages/Loom grep -n '<symbol>'` (a submodule, so a plain `git grep` in Telegram skips it). Dictator: `git -C tools/agent-harness grep`.
- **TelegramCore and Postbox:** in `submodules/telegram-ios` (read-only for us). In a worktree without it, link it with `agent-scratch/link-pins.sh <worktree>` and never commit the links.

## In the running Debug app

- `tools/tgdev/tgdev screens` lists the visible Loom screens; `tgdev tree` prints elements with ids, frames and text ([tools/dev-inspector.md](loom/tools/dev-inspector.md)).
- ⌘⌥L opens the front Loom screen's source in Loom Developer ([tools/loom-developer.md](loom/tools/loom-developer.md)); `tgdev tree` lists the ids of the elements on screen.
- Every chat row has a Loom subtree; a `Media("chatsurface:…")` node inside one is a widget or assistant card with its own document ([START_HERE §2](START_HERE.md#2-chat-history-and-message-bubbles)).

## Common destinations

| Thing | Where |
|---|---|
| Chat history rows and bubbles | `packages/ChatUI`: `prepareEntries` in `ChatHistoryPipeline.swift`, `ChatCompact*Item`, `chat.history.list.drawn.loom`, `chat.history.drawn.*.loom` |
| Chat list rows | `packages/ChatListUI`: `chatlist.list.loom` hosted by `ChatListLoomBody` |
| Settings pages | `packages/SettingsUI/Sources/SettingsUI/Loom/settings.*.loom` with `*LoomLibrary.swift` next to them |
| App-wide Loom functions | `ui`: `packages/InputDataUI/Sources/InputDataUI/LoomInterfaceActions.swift`; `navigate`, `account`: `Telegram-Mac/packages-integration/hooks/LoomUIInstall.swift` |
| Colours, fonts and images of documents | `packages/ColorPalette/Sources/ColorPalette/DocumentColors.swift`, `packages/InputDataUI/Sources/InputDataUI/TelegramLoomTheme.swift` and `TelegramLoomImages.swift` |
| Library declarations | `packages/LoomTelegram/Sources/LoomTelegram/Resources/TelegramLibraries.json` |
| Telegram components (`Card`, `Row`, …) | `packages/LoomTelegram/Sources/LoomTelegram/Resources/prelude.loom` (the core), `families/<family>.loom` (contracts by family) and `prelude.md` |
| Screen hosts | `packages/InputDataUI/Sources/InputDataUI/` (`LoomScreens`, `LoomScreenRegistry`, `LoomScreenController`, `LoomScreenModal`) |
| Hook installers and app actions | `Telegram-Mac/packages-integration/hooks/` |
| XPC services and clients | `Telegram-Mac/<Name>Service/`, `packages/<Name>XPC` |
| Preferences | `packages/InAppSettings` (`DeviceSettings`, `AccountPreferences`) |
| Strings | `Telegram-Mac/en.lproj/Localizable.strings` (UTF-16) |
| Flow tests | `packages/LoomTelegram/Tests/LoomTelegramTests/<Screen>FlowTests.swift` |
| Crash reports | [CRASH_REPORTS.md](CRASH_REPORTS.md) |
