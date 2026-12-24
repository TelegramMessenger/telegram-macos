# Live reload in Telegram

Run a Debug build from Xcode and edit the `.loom` file in the checkout. The app finds the checkout from its build source path or its working directory. Set `TG_LOOM_SOURCE_ROOT` to an absolute checkout path when using a build made elsewhere. Set it to an empty string to disable checkout watching.

For example, leave a chat and a pushed page open, then change `meta layout` in `packages/ChatListUI/Sources/ChatListUI/Loom/main.split.loom` from `"leading"` to `"trailing"`. The same sidebar moves to the right and the navigation stack stays open. Saves and in-place writes both work.

Press ⌘⌥L to edit the front screen or pick a bundled document by id. **Live** applies successful edits to the running app. ⌘S applies the current edit once. The editor writes the configured Debug override directory. A valid override takes precedence over the checkout copy. Use **Settings → Developer → Loom → Reset Loom Overrides** or remove the individual override to go back to the checkout. Sensitive documents can be edited from the checkout.

## Preview a skin in Debug

Select Telegram Desktop in Settings and run `python3 -B skins/pack.py skins/tdesktop --watch` from the checkout. Save changes to the folder's JSON files, the drawer or the component sources. The packer replaces the archive atomically. Debug watches the active skin in `skins/OfficialSkins` (build products the app build writes, not committed) and compiles changes in XPC as a temporary preview. The last working appearance stays on screen if a change fails. Check the app log for `Loom skin preview` errors.

Stop the watcher with Ctrl-C. Reselect the skin to return to the bundled version. The preview never overwrites the app bundle. Build once for Swift changes, new contract signatures or a changed parent. The watcher handles the selected child skin.

## What reloads

| Consumer | On a checkout edit |
| --- | --- |
| Normal screens, settings rows, paged modals, popovers, chat input/header and chat list, app shell, call chrome, widget cards | The same controller and Loom view update. State slots and scroll position carry over where the new document supports them. |
| Embedded headers, rows and controls | They follow the same checkout revision as a pushed screen; view metadata and content refresh together. |
| Screen meta of an open screen | See [Meta of an open screen](#meta-of-an-open-screen): header, close button, bottom button, background and size apply in place; a presentation change reopens the screen. |
| Modal chrome `modal.chrome` | Open modals reload `packages/InputDataUI/Sources/InputDataUI/Loom/modal.chrome.loom` in place and keep its state (size, header, footer); modals opened later use the edit too. |
| Main split `main.split` | The split reads the new side and animates the existing sidebar; its panes stay attached. |
| Chat history list and drawn bubble templates | The active list reloads, keeps the visible row where possible, and rebinds drawn row resources and height hints. Swift-hosted bubble views keep their media factory. |
| `ui.menu`, peer identity | Direct hosts follow checkout and editor overrides; open menus remeasure. |
| Telegram prelude and override `components.loom` | Edits to `prelude.loom` or a file in `families/` recompile registered documents. Relative Loom modules in a document's folder invalidate the documents that import them. A `components.loom` in the override folder recompiles every screen that isn't locked or sensitive in the background ([user prelude](../screens/files-and-overrides.md#user-prelude)); while it exists, a checkout edit of a screen shows once the recompile with it finishes. |
| Library declarations `packages/LoomTelegram/Sources/LoomTelegram/Resources/TelegramLibraries.json` | Open screens recompile against the checkout declarations. A call that has no Swift implementation yet runs on a Debug stub that answers from the screen's `.mock.json` ([add a library function live](../screens/app-data.md#recipe-add-a-library-function-live)). |
| Mock files `<id>.mock.json`, `<id>.mock.loom` | Stubbed functions read the new data and open stubbed sources deliver it again. |
| Loom theme and localization | Open views refresh changed values (see Shared inputs). |
| Loom2D and Loom3D content | The host reload replaces the document and reattaches its plugins. |
| Widget sandbox and attachments | They keep their own delivery and trust rules. |

To check that checkout watching is active, change a visible string in an open screen's `.loom` and watch it update. If nothing happens, set `TG_LOOM_SOURCE_ROOT=<absolute checkout path>` when launching the app.

## Meta of an open screen

A host compares the old and new meta when a revision arrives and applies the difference without closing the screen.

| Meta | Applied in place |
| --- | --- |
| `title`, `meta closeButton`, `meta headerContentInset` | The modal header shows or drops the title and the close button, and the content inset moves; the modal grows or shrinks by the header height when the header appears or goes away. A pushed screen updates its navigation title. |
| `meta button`, `meta buttonState`, `buttonEnabled`, `buttonStyle` | The footer button takes the new title and reads the new state slot. A title the host passed in Swift is kept. |
| `meta background`, `meta modalBackground`, `meta modalListBackground`, `meta border` | The Loom background token and the modal container fill, border and shadow update. |
| `meta modalBackgroundState`, `modalListBackgroundState`, `borderState`, `headerState`, `headerContentInsetState`, `titleState` | The modal reads the named slots again, or goes back to the static keys when one is removed. |
| `meta width`, `meta height` | The modal resizes with the normal 0.2 s resize animation; `height` applies to `size = "fixed"` modals, the others measure their content. Removing `width` goes back to 340. |
| `done`, `rightButton`, `barButtons`, `backIcon` on a pushed screen | The navigation bar rebuilds that side and crossfades it in. |
| A page pushed inside a modal | The modal header and footer follow the page's new meta. |

These need a new host, so in Debug the screen closes and opens again: a change of `meta presentation` (push, modal, popover), and for modals a footer that appears or goes away (`button` added or removed) or a change of `size`, `fullScreen`, `cancelButton`, `buttonFooter`, `buttonLayout`, `cancelStyle`, `buttonHeight`, `buttonHeightState`, `buttonInset`, `contentFlowsBehind`, `buttonShadow`, `footerFade`, `backdrop` or `dim`. A full-screen modal whose header appears or goes away reopens too: the chrome builds a new content element for the header, and without a rounded corner the engine leaves the screen's view out of the window, so the host checks for that after applying the meta and reopens. The new host is built the way the screen was opened (`LoomScreens.make`, or the registry entry for `LoomScreens.open`/`controller`, including its `configure`), with the current values of the document's state slots (secret slots and `sensitive` documents carry nothing). The opener's `onResult` and `onClose` move to the new host and the old host doesn't report a close; an old modal skips its `close` handler. A modal opens in the same window; a pushed screen goes to the same navigation, or the account's root navigation when it was a modal or popover.

Reopening needs a host that `LoomScreens.make` built while the live registry was installed. Screens built another way (pages pushed with `pushPage`, embedded screens, sections) keep the in-place update only. A pushed screen is reopened only while it is the top of a navigation stack that has a screen under it. A change to `popover` is logged and not reopened, because there is no anchor to show it from; reopen it from its button. Swift code that holds the old controller keeps the closed one. Other meta (`priority`, `single`, popover size and background and the like) takes effect on the next open, as before.

## Shared inputs

- Edit `packages/LoomTelegram/Sources/LoomTelegram/Resources/prelude.loom` or the family file that holds the component (`families/<family>.loom`; plain Loom source; `{{barFadeColors}}` and `{{barFadeStops}}` are filled in by `LoomPrelude.expand`). Command-line tools such as `loomc` and Debug builds read it from the checkout, so editing it needs no Swift rebuild. The current compiled build still supplies the Swift-generated bar gradient values. A running Debug app therefore can't show the old look of a component you already edited: take the before shot first, or compare offline with `loom shot` on both versions.
- Edit the active language's `Telegram-Mac/<language>.lproj/Localizable.strings` to test Loom localization. Keys changed from the bundled copy overlay the active language.
- Strings reload live in Debug. A save to `Telegram-Mac/en.lproj/Localizable.strings` reloads the app's English table from the checkout (`reloadEnglishCatalog(from:)` in Localization) and refreshes open Loom views within about a second, with no rebuild or relaunch. New keys resolve in `l10n()` right away. Generated Swift `L.*` accessors return changed values of existing keys the next time they are read; a new accessor still needs a build. Edited English keys win over a downloaded English language pack, and fill missing keys in other languages.
- Create `Telegram-Mac/LoomTheme.local.json` for temporary Loom token edits, for example `{"colors":{"accent":"#d86539"},"fonts":{"row":{"size":15,"weight":"medium"}}}`. Colors accept six-digit RGB or eight-digit RGBA. Remove the file to restore the app palette. Swift palette and image registry implementation changes need a rebuild.

## Timing and limits

One FSEvents stream watches the checkout's package and app source trees with 40 ms event latency. The registry indexes by document filename and dispatches a background compile for each changed input through the installed compiler. If macOS refuses the stream, an 80 ms timer checks timestamps for registered sources and shared inputs. Other documents are checked when first opened. Open hosts apply revisions on the main thread. A warm single-document edit targets roughly 200 ms. First compiler startup, large saves, a prelude rebuild across many screens, and busy main threads can take longer.

Checkout edits compile in `LoomCompileService`, which exits outside the app sandbox. While the checkout's `TelegramLibraries.json` differs from the bundled copy, they compile in-process instead, because the service only knows the bundled declarations. When the service fails (an app built with `CODE_SIGNING_ALLOWED=NO`, whose service refuses to run unsigned, or a service that stops or times out), the registry logs `compiling in-process` and compiles every later checkout edit in-process for the rest of the session, so unsigned agent builds follow the checkout too: screens, documents hosted in a screen, such as `chat.input`, and the parts they import.

Release compiles out the checkout registry, its subscriptions, the cache revision checks, the in-place meta updates, the reopen, the chrome reload and the library stubs, and the shipped app has no override directory.

Syntax errors and state-contract failures preserve the previous valid checkout document. Removing the checkout source returns that id to its bundled document. A change to the kind of presentation (push, modal, popover) closes and reopens the screen in Debug ([Meta of an open screen](#meta-of-an-open-screen)). Swift code and assets still go through the build. Keep ids unique; `.loomb` files are build products generated by `LoomScreensPlugin` and are never committed.

| Event | Registry and host state |
| --- | --- |
| Save a valid edit | Publish a new document revision. Subscribers read the latest revision and update on the main thread. |
| Compiler rejects an edit | Keep showing the last valid document. |
| Remove the checkout edit or restore the bundled source | Publish a revision that invalidates the cached edit and returns subscribers to the bundle. |
| Host closes | Its subscription ends with it. The available revision can be used on the next open. |
