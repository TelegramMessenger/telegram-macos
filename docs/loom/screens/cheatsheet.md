# Loom screen cheat sheet

The short reference for building or changing an app screen. The walkthrough with a worked example is [START_HERE §5](../../START_HERE.md#5-creating-a-new-screen). For the language, run `loom docs start`, then `state`, `layout`, `lists`, `overlays` and `recipes`. For the components, run `loom docs prelude` ([prelude.md](../../../packages/LoomTelegram/Sources/LoomTelegram/Resources/prelude.md)).

## Changing a screen: seconds, not minutes

Edit `packages/<Pkg>/Sources/<Pkg>/Loom/<id>.loom` in the checkout. The running Debug app re-renders the open screen within a second, and English strings in `Localizable.strings` reload live too. Look at it with `tools/tgdev/tgdev shot --window <id> -o shot.png`, then commit. For a new string, also run `python3 -B tools/l10n gen` (about 2 s).

Don't build or relaunch the app, and don't run `loom check`, `loom test`, flow tests, `compile-screens` or `--affected` for a markup-only change. CI compiles every screen, and `tools/tgprecommit` says "Markup only: no tests". Run tests only when Swift changes: the library, host or engine ([START_HERE §4](../../START_HERE.md#4-fixing-a-ui-bug)).

## New screen: the full loop

```
export PATH="$PWD/tools/loom:$PATH"
(cd packages/<Pkg>/Sources/<Pkg>/Loom && loom new screen <area>.<name>)   # writes <id>.loom, .test.loom and .mock.json in the current folder
loom docs libraries                           # the functions that already exist; reuse before adding
loom check <area>.<name>                      # 0 errors, 0 warnings
loom test <area>.<name>                       # the fixture tests
loom shot <area>.<name> --all <dir>           # every scenario, light and dark: look at every PNG
T=../loom-ui-refactoring/tools/testcache.sh
$T "$PWD" -- --filter <Name>FlowTests          # the flow test
$T "$PWD" --compile-screens && $T "$PWD" --affected
python3 ../loom-ui-refactoring/tools/lint-hosts.py <host.swift> <Library.swift>
python3 -B tools/l10n gen                     # when you added or changed strings
```
Then check it live in the Debug app ([live-reload.md](../tools/live-reload.md), [dev-inspector.md](../tools/dev-inspector.md)) and land it ([START_HERE §11](../../START_HERE.md#11-landing)).

## The files of a screen

| File | Contents |
|---|---|
| `Sources/<Pkg>/Loom/<id>.loom` | `title`, `meta`, `import`s, `state` slots (the contract), `on` handlers, the view tree. `LoomScreensPlugin` builds the `.loomb`; never commit it. |
| `Sources/<Pkg>/<Feature>LoomLibrary.swift` | `make(context:…) -> LoomLibraries` with `implementSource`, `implementAction` and `implement` (pure). Per-screen state lives in its closures. |
| The package's `<Feature>LoomScreens` enum (`grep -n 'register()' Telegram-Mac/packages-integration/hooks/AppActionsInstall.swift` finds it) | `LoomScreenRegistry.register("<id>", bundle: .module) { context, arguments in <Feature>LoomLibrary.make(…) }`, installed from `installLoomScreens()` (`Telegram-Mac/packages-integration/hooks/AppActionsInstall.swift`), or a direct `LoomScreens.make(.bundled(id:bundle: .module), …, libraries:)` host. No logic ([registry.md](registry.md)). |
| `packages/LoomTelegram/Sources/LoomTelegram/TelegramLibraries.swift` | `LoomLibrary(name:summary:functions:)` with `LoomFunction(name, kind: .source/.action/.pure, access: .app/.user/.public, summary:)`, added to `declarations`. |
| `packages/LoomTelegram/Tests/LoomTelegramTests/<Name>FlowTests.swift` | Compiles the real `.loom`, stubs every function, taps by id, and asserts calls and state (copy `FrozenAccountFlowTests`). |
| `Telegram-Mac/en.lproj/Localizable.strings` | New keys (UTF-16), followed by a `tools/l10n gen` run. |
| `Telegram-Mac/packages-integration/hooks/LoomUIInstall.swift` | Only for a new `icon.*` name in `loomNamedImages`, or a new app-wide `ui`/`navigate`/`account` function. |

## Skeletons

A pushed settings page:
```
title "Settings.Example.Title"

import example
import ui

state enabled = false from example.enabled()

on toggle(id) { example.setEnabled(!enabled) }
on open(id) { if id == "more" { example.openMore() } }

Screen {
    SectionGap()
    Card {
        SwitchRow(title: l10n("Settings.Example.Toggle"), on: enabled, id: "toggle")
        RowSeparator()
        LinkRow(title: l10n("Settings.Example.More"), id: "more")
    }
    Footer(text: l10n("Settings.Example.Footer"))
}
```

A modal with a primary button needs:
- `meta presentation = "modal"`;
- `meta button = "<Key>"`, which runs `on primary()`;
- `meta returnKey = "primary"`;
- `ui.done(value)` to close with a result.

The other `meta` keys are `done`, `doneState`, `closeButton`, `rightButton`, `barButtons`, `sections`, `search`, `analytics` and `scrollEndDistance`. They are described in `loom docs screens` and [telegram-language-notes.md](../telegram-language-notes.md).

## Need → component

| Need | Loom |
|---|---|
| Section gap, header, footer | `SectionGap()`, `Header(text:)`, `Footer(text:)` (markdown links emit `link(url)`) |
| A group of rows | `Card { row; RowSeparator(); row }` (`Card(trailing: 0)` when it ends in a custom row) |
| Plain, link, value, destructive row | `Row(id:) { RowTitle(text:); Spacer() }`, `LinkRow(title:, id:)`, `Row { RowTitle; Spacer(); RowValue(text: v).lineLimit(1).padding(leading: 16); RowNext() }`, `ActionRow(title:, id:, color: "red")` |
| Switch, check, loading, selector | `SwitchRow(title:, on:, id:)`, `RowCheck(on:)`, `RowLoading()`, `SelectorRow(title:, value:, id:)` with `on select(id) { ui.menu("picked", items) }` |
| Icon or description | `RowIcon(name: "icon.x")` first, then `RowSeparator(inset: iconWidth + 10)`; `Row(id:, height: 48) { RowTitleDesc(title:, desc:) … }` |
| Text input | `InputRow(text: $slot, id:, placeholder:, limit:, secure:)`, `SearchRow`, `RichInputRow` |
| Sliders | `StepSliderRow(value:, steps:, id:)` + `on select(id, index)`; `PreciseSliderRow(value: 0…1, id:)` + `on update(id, value)` |
| Peers | `import peers`, `state peers = [] from peers.get(ids)`, `PeerRow(…)`; the host passes `images:` (`LoomPeerAvatars`) |
| Empty and loading states | `FillScreen(bottom: 0) { EmptyState(text:, header:, icon:) }`, `LoadingState()`, `ShimmerBlock` |
| Sticker header | `StickerHeader(source: "lottie:x", text:)` |
| Charts | `StatsChart(chart:, detail:)` |
| Long lists, grids | `ScrollView { List { for x in xs key x.id { … } } }`, `LazyGrid(…)` ([START_HERE §6](../../START_HERE.md#6-lists)) |
| Reorder | `for x, i in list key x.id { … }.onMove { … }`, `.moveDisabled(cond)` |
| Confirm, alert, toast, menu, close | `ui.confirm("event", title, text, button)`, `ui.alert`, `ui.info`, `ui.toast`, `ui.menu("event", items)`, `ui.done(value)`, `ui.closeModals()` |
| Scroll to a row and flash it | `.id("row")` and `ui.reveal("row")` (it waits until the row exists) |

Row events:
- `SwitchRow` emits `toggle`.
- `Row`, `LinkRow` and `ActionRow` emit `open`.
- Disabled rows emit `disabled`.
- Every row emits `menu` on right click.

The row's `id` is the first argument. Other views use `.onTap { … }` and `.onMenu { emit("menu", id) }`.

Fonts: `.row` 14, `.body` 13, `.title` 15 medium, `.caption` 11.5. Colours: `text`, `secondary`, `listGray`, `accent`, `red`, `green`, `card`, `background`, `separator`, `highlight` (`loom docs theme`).

## Mistakes reviewers keep fixing

1. **Logic in the host.** The host only registers the id or calls `LoomScreens.make`. Validation, formatting, navigation and confirmations go in the `.loom` or the library.
2. **Globals, associated objects or static stores.** Per-screen state lives in `<Feature>LoomLibrary.make(context:…)`, passed as `libraries:`.
3. **Hosts returning an empty `ViewController()`.** `LoomScreens.make`, `controller` and `modal` return optionals; handle `nil` in every caller.
4. **Avatars set from a source.** Return a `LoomPeerAvatars` from `make` and pass it as `images:`.
5. **`.frame(…)` followed by `.padding(…)`.** The padding goes inside the frame. Use `.margin()` or put the padding first.
6. **Value rows that wrap.** Use `.lineLimit(1)` on `RowValue`/`Text`, 16 pt after the title.
7. **Bottom paddings that compensate text.** A `Text` box is already as tall as its layout; never add `.padding(bottom: 1/2/3)`.
8. **Modal inset overrides, controller or modal subclasses, new `meta` keys.** Modal content starts at 46 pt; a button-less modal is 10 pt shorter.
9. **Feature functions in `navigate`/`ui`, duplicate helpers or icons.** Check `loom docs libraries`, `loomNamedImages` and the existing `*LoomLibrary.swift` files first.
10. **Guessed SwiftUI names.** An unknown modifier is a compile error. Look it up with `loom docs <name>`; `loom docs start` lists the SwiftUI names that have a Loom form.
11. **Strings without regeneration.** A new or moved `l10n("Key")` needs `python3 -B tools/l10n gen`, or CI localization fails.
12. **Comments in code.** Only `//TODOLANG` and `//TODOLOOM(<id>)` are allowed.
