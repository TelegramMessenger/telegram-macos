# Mockups

Mockups are Loom files that a designer or an agent drops into the checkout to see a design inside the running **Debug** Telegram app within a second, then tweak it there. A mockup opens as a modal or as a page in the main navigation, runs on fake data only and reloads in place every time its file is saved.

- Folder: `mockups/` at the repository root. Everything in it except `README.md` and the `example*` files is git-ignored.
- Core: `packages/Loom/Sources/LoomTools/Mockups/LoomMockups.swift` (discovery, compiling, the `mock` library, images, folder watching, presentation routing)
- App: `Telegram-Mac/packages-integration/hooks/LoomDebugPreview+Mockups.swift` (opening, live reload, the Developer menu, the `mock` inspector command)
- CLI: `tools/tgdev/tgdev mock …` through the [Dev Inspector](dev-inspector.md)
- Tests: `packages/Loom/Tests/LoomTests/LoomMockupsCompileTests.swift`, `packages/Loom/rust/mockups/tests/mockups.rs`

All of it is compiled only with `DEBUG`.

## Workflow: from a design picture to the app

1. Run a Debug build with **Settings → Developer → Dev Inspector** on ([dev-inspector.md](dev-inspector.md)).
2. Look at the screenshot of the design and write `mockups/<name>.loom`. Use the prelude components that real screens use (`Screen`, `SectionGap`, `Header`, `Card`, `LinkRow`, `SwitchRow`, `ActionRow`, `Footer`, `FillScreen`, `PeerRow`, …) and the theme tokens (`.text`, `.secondary`, `.accent`) so the mockup looks like the app. [../screens/cheatsheet.md](../screens/cheatsheet.md), [../screens/playbook.md](../screens/playbook.md) and the bundled screens in `packages/*/Sources/*/Loom/` are the best references.
3. Put fake data into `mockups/<name>.json` when the design shows lists, names or numbers.
4. Open it:
   ```sh
   tools/tgdev/tgdev mock list
   tools/tgdev/tgdev mock open <name>            # presentation from the file's meta
   tools/tgdev/tgdev mock open <name> --modal    # or --page
   ```
5. `tools/tgdev/tgdev shot -o /tmp/<name>.png` and compare with the design.
6. Edit and save the `.loom` or `.json`. The open mockup recompiles and re-renders in place and stays where it is on screen. `tools/tgdev/tgdev mock reload <name>` forces it and prints compile errors.
7. Repeat 5–6. When the design is settled, move the file into a package as a real screen ([START_HERE §5](../../START_HERE.md#5-creating-a-new-screen)) and bind real data there.

### Adapting the design to the app

The rule above all others: a mockup uses what the app already has. Colours, fonts, icons (`icon.*`, `menu_*`) and components come from the theme and the prelude; don't add new colours, sizes or components for a mockup. If the design needs something the theme lacks, say so instead of inventing it.

Most design pictures are iOS screenshots. Build what the macOS app would show, not a copy of the phone:
- Grouped blocks (info tables, cards, rows) have an opaque `card` background, as in the app's screens. Only the modal or page background shows between them. In a key/value table, the key column is `surface` with a `separator` border.
- iOS context menus and popovers in a screenshot (a floating "Delete" pill) are a `…` header button: `meta rightButton = "more"`, `state more = ["image": "icon.chatActions", "label": "VoiceOver.Common.More", "hidden": false]`, `on rightButton() { ui.menu(...) }`.
- Colours come from the theme, never from the picture or made-up hex/alpha values: `text`, `secondary`, `muted`, `accent`, `accentText`, `background`, `groupedBackground`, `surface`, `card`, `separator`, `red`, `green`, … (`packages/Loom/Sources/LoomCore/ThemeDefaults.swift`). A tint of a token (`.background("accent", opacity: 0.12)`) is fine; a raw `#rrggbb` is only for designs that have no theme equivalent (gift backdrops, brand art).
- Every context menu item has an animated (Lottie) icon on the left: `"icon": "menu_<name>"` (`menu_delete`, `menu_edit`, `menu_copy`, `menu_share`, …; see `ui.menu` calls in `packages/*/Sources` for the names). Destructive items add `"destructive": true`.
- Drop iOS-only chrome: the status bar, the sheet grabber, the home indicator. Sheets become a centred modal with the close button on the left and the wide button from `meta button`.
- Keep the app's sizes: 13 pt body text, 18–20 pt titles, the modal's own button, not the larger iOS metrics.
- Don't put content under the modal header: the header blurs what is behind it.

People can open mockups without the CLI: **Settings → Developer → Loom → Mockups** shows a menu of every mockup with **Open**, **As Modal** and **As Page**.

## Files

| File | Meaning |
|---|---|
| `<name>.loom` | The mockup. The name may contain letters, digits, `-`, `_` and `.` |
| `<name>.json` (optional) | Fake data: one JSON object (up to 64 KB) |
| images (optional) | PNG or JPEG files next to the mockup, used as `Image("mockup:<file>")` |

The mockup compiles in-process with the current checkout prelude (`packages/LoomTelegram/Sources/LoomTelegram/Resources/prelude.loom`, edits apply without a rebuild), the Telegram library declarations, the `mock` library, and relative Loom modules from `mockups/`.

### Presentation

| Source | Result |
|---|---|
| `--modal` / `--page` on `tgdev mock open`, or a Developer menu choice | Wins |
| `meta presentation = "modal"` | A standard Loom modal. `meta width`, `height`, `button`, `cancelButton`, `closeButton`, `buttonFooter` work as in real modals; the primary button fires `on primary()` |
| `meta presentation = "push"` or nothing | A page pushed into the main navigation (the right column), with the `title` in its header |

Changing the presentation needs the mockup to be opened again; every other change reloads in place.

A mockup has no screen id, so a selected skin doesn't style it: it gets the skin's font but neither its component implementations nor its palette keys. To look at a skin's implementation, copy it into `mockups/` under another name and call that. A skin-only palette key (such as tdesktop's `toast`) resolves to the built-in key it derives from. For skin colours use a real screen or `LOOM_SKIN_SOURCE=… loom shot` ([skins/architecture.md](../skins/architecture.md)).

### Fake data

Every top-level key of `<name>.json` that matches a `state` in the mockup replaces that state's initial value, so the `.loom` keeps placeholder values and the JSON drives what is shown. Any key can also be read with `mock.state("key")`.

```json
{
  "profile": {"name": "Jane Doe", "phone": "+1 555 0100"},
  "notifications": true,
  "sessions": [
    {"id": "1", "device": "MacBook Pro", "place": "Amsterdam"},
    {"id": "2", "device": "iPhone 17", "place": "Berlin"}
  ]
}
```

```
state profile = ["name": "", "phone": ""]
state sessions = []
```

Saving the JSON reloads the mockup with the new data.

### The `mock` library

| Function | Kind | Does |
|---|---|---|
| `mock.state(name)` | pure | The value under `name` in `<name>.json`, or nil |
| `mock.toast(text)` | action | Shows `text` in a toast |
| `mock.log(text)` | action | Writes `text` to the app log |
| `mock.close()` | action | Closes the modal or pops the page |

`ui` actions that only change presentation (`ui.done()`, menus, confirms) keep working.

## Sandbox

- Mockups get no account: no Telegram sources or actions are bound, and they run at `user` trust, so app-only library functions (`access: .app`) are refused even if the environment implements them. A mockup cannot read chats, send messages or change settings; its buttons can only toast, log and close.
- `tgdev mock open` and `reload` only present things, so they work while Allow Input is off. They still need the app's main window, so on a fresh isolated profile (`not_found: A logged-in account not found`) launch with `TG_OFFLINE_SEED=<any empty folder>` to get the offline fixture account.
- Mockup names are checked before any file access, so names cannot leave `mockups/`.
- A compile error keeps the last good version on screen and is logged (`Mockup <name> keeps its last version: …`); `tgdev mock reload` returns it as `compile_failed` with line and column.

## Examples

- `mockups/example.loom` + `example.json`: a settings-style page with a profile row, a switch, a session list from the JSON and a red action.
- `mockups/example-modal.loom`: a modal with a close button, a primary button and text.

```sh
tools/tgdev/tgdev mock open example
tools/tgdev/tgdev mock open example-modal
```
