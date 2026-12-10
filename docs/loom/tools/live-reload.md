# Live reload in Telegram

Run a Debug build from Xcode and edit the `.loom` file in the checkout. The app finds the checkout from its build source path or its working directory. Set `TG_LOOM_SOURCE_ROOT` to an absolute checkout path when using a build made elsewhere. Set it to an empty string to disable checkout watching.

For example, leave a chat and a pushed page open, then change `meta layout` in `packages/ChatListUI/Sources/ChatListUI/Loom/main.split.loom` from `"leading"` to `"trailing"`. The same sidebar moves to the right and the navigation stack stays open. Saves and in-place writes both work.

Press ⌘⌥L to edit the front screen or pick a bundled document by id. **Live** applies successful edits to the running app. ⌘S applies the current edit once. The editor writes the configured Debug override directory. A valid override takes precedence over the checkout copy. Use **Settings → Developer → Loom → Reset Loom Overrides** or remove the individual override to go back to the checkout. Sensitive documents can be edited from the checkout.

## What reloads

| Consumer | On a checkout edit |
| --- | --- |
| Normal screens, settings rows, paged modals, popovers, chat input/header and chat list, app shell, call chrome, widget cards | The same controller and Loom view update. State slots and scroll position carry over where the new document supports them. |
| Embedded headers, rows and controls | They follow the same checkout revision as a pushed screen; view metadata and content refresh together. |
| Main split `main.split` | The split reads the new side and animates the existing sidebar; its panes stay attached. |
| Chat history list and drawn bubble templates | The active list reloads, keeps the visible row where possible, and rebinds drawn row resources and height hints. Swift-hosted bubble views keep their media factory. |
| `ui.menu`, peer identity | Direct hosts follow checkout and editor overrides; open menus remeasure. |
| Telegram prelude and override `components.loom` | Edits to `prelude.loom` recompile registered documents. Relative Loom modules in a document's folder invalidate the documents that import them. A `components.loom` in the override folder recompiles every screen that isn't locked or sensitive in the background ([user prelude](../screens/files-and-overrides.md#user-prelude)); while it exists, a checkout edit of a screen shows once the recompile with it finishes. |
| Loom theme and localization | Open views refresh changed values (see Shared inputs). |
| Loom2D and Loom3D content | The host reload replaces the document and reattaches its plugins. |
| Widget sandbox and attachments | They keep their own delivery and trust rules. |

To check that checkout watching is active, change a visible string in an open screen's `.loom` and watch it update. If nothing happens, set `TG_LOOM_SOURCE_ROOT=<absolute checkout path>` when launching the app.

## Shared inputs

- Edit `packages/LoomTelegram/Sources/LoomTelegram/Resources/prelude.loom` (plain Loom source; `{{barFadeColors}}` and `{{barFadeStops}}` are filled in by `LoomPrelude.expand`). Command-line tools such as `loomc` and Debug builds read it from the checkout, so editing it needs no Swift rebuild. The current compiled build still supplies the Swift-generated bar gradient values.
- Edit the active language's `Telegram-Mac/<language>.lproj/Localizable.strings` to test Loom localization. Keys changed from the bundled copy overlay the active language.
- Strings reload live in Debug. A save to `Telegram-Mac/en.lproj/Localizable.strings` reloads the app's English table from the checkout (`reloadEnglishCatalog(from:)` in Localization) and refreshes open Loom views within about a second, with no rebuild or relaunch. New keys resolve in `l10n()` right away. Generated Swift `L.*` accessors return changed values of existing keys the next time they are read; a new accessor still needs a build. Edited English keys win over a downloaded English language pack, and fill missing keys in other languages.
- Create `Telegram-Mac/LoomTheme.local.json` for temporary Loom token edits, for example `{"colors":{"accent":"#d86539"},"fonts":{"row":{"size":15,"weight":"medium"}}}`. Colors accept six-digit RGB or eight-digit RGBA. Remove the file to restore the app palette. Swift palette and image registry implementation changes need a rebuild.

## Timing and limits

One FSEvents stream watches the checkout's package and app source trees with 40 ms event latency. The registry indexes by document filename and dispatches a background compile for each changed input through the installed compiler. If macOS refuses the stream, an 80 ms timer checks timestamps for registered sources and shared inputs. Other documents are checked when first opened. Open hosts apply revisions on the main thread. A warm single-document edit targets roughly 200 ms. First compiler startup, large saves, a prelude rebuild across many screens, and busy main threads can take longer.

Release compiles out the checkout registry, its subscriptions and the cache revision checks, and the shipped app has no override directory.

Syntax errors and state-contract failures preserve the previous valid checkout document. Removing the checkout source returns that id to its bundled document. A change to the kind of presentation (push, modal, popover) takes effect the next time the host is created. Swift code and assets still go through the build. Keep ids unique; `.loomb` files are build products generated by `LoomScreensPlugin` and are never committed.

| Event | Registry and host state |
| --- | --- |
| Save a valid edit | Publish a new document revision. Subscribers read the latest revision and update on the main thread. |
| Compiler rejects an edit | Keep showing the last valid document. |
| Remove the checkout edit or restore the bundled source | Publish a revision that invalidates the cached edit and returns subscribers to the bundle. |
| Host closes | Its subscription ends with it. The available revision can be used on the next open. |
