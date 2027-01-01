# Loom screen cheat sheet

The short reference for building or changing an app screen. The walkthrough with a worked example is [START_HERE §5](../../START_HERE.md#5-creating-a-new-screen). For the language, run `loom docs start`, then `state`, `layout`, `lists`, `overlays` and `recipes`. For the components, run `loom docs prelude` ([prelude.md](../../../packages/LoomTelegram/Sources/LoomTelegram/Resources/prelude.md)).

## Changing a screen: seconds, not minutes

Edit `packages/<Pkg>/Sources/<Pkg>/Loom/<id>.loom` in the checkout. The running Debug app re-renders the open screen within a second, and English strings in `Localizable.strings` reload live too. Look at it with `tools/tgdev/tgdev shot --window <id> -o shot.png`, then commit. For a new string, also run `python3 -B tools/l10n gen` (about 2 s).

Don't build or relaunch the app, and don't run `loom test`, flow tests, `compile-screens` or `--affected` for a markup-only change. CI compiles every screen, and `tools/tgprecommit` runs `loom check` once, before the commit: it fails on an error and on a finding that isn't recorded in `tools/lint-loom-check.baseline.json`. `loom check <id> --fix` writes the certain repairs. Run tests only when Swift changes: the library, host or engine ([START_HERE §4](../../START_HERE.md#4-fixing-a-ui-bug)).

## New screen: the full loop

```
export PATH="$PWD/tools/loom:$PATH"
(cd packages/<Pkg>/Sources/<Pkg>/Loom && loom new screen <area>.<name>)   # writes <id>.loom, .test.loom and .mock.json in the current folder
loom docs libraries                           # the functions that already exist; reuse before adding
loom check <area>.<name> --fix                # writes the certain repairs; 0 errors, 0 warnings is the goal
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
| `Sources/<Pkg>/<Feature>LoomLibrary.swift` | Only when the [app data layer](app-data.md) lacks a read or action. `make(context:…) -> LoomLibraries` with typed bindings (`libraries.bind.<library>.<function> { … }`, see [Library code](#library-code)). Per-screen state lives in its closures. |
| The document's header | `requires account, <slot>`, `state` parameters and `meta` expressions say how the screen opens. No Swift registration ([registry.md](registry.md)). |
| `packages/LoomTelegram/Sources/LoomTelegram/Resources/TelegramLibraries.json` | Library record with a `name`, `summary`, and `functions`. Each function has a `name`, `kind`, `access`, and `summary`. |
| `packages/LoomTelegram/Tests/LoomTelegramTests/<Name>FlowTests.swift` | Compiles the real `.loom`, stubs every function, taps by id, and asserts calls and state (copy `FrozenAccountFlowTests`). |
| `Telegram-Mac/en.lproj/Localizable.strings` | New keys (UTF-16), followed by a `tools/l10n gen` run. |
| `Telegram-Mac/packages-integration/hooks/LoomUIInstall.swift` | Only for a new app-wide `navigate`/`account` function. `ui.*` functions are in `packages/InputDataUI/Sources/InputDataUI/LoomInterfaceActions.swift`, an `icon.*` name is a key of `TelegramIconsTheme` (underscores and dots don't matter), `theme:<asset>:<colour>` names any other asset, and only names that are neither are listed in `TelegramLoomImages.swift` next to it. |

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

## Present a modal

Use `ui.modal("screen.id", state, "event")` in a document. The destination calls `ui.done(value)` and the caller receives `on event(value)`. Pass `["source": "rowId", "style": "alert"]` as the fourth argument to morph from a row. The document styles are `sheet`, `alert`, `fade` and `overlay`.

Use `ui.open("screen.id", state, "modal")` when no result is needed. Use `ui.forward` to replace the current modal and `navigate.back()` to dismiss it.

Swift callers use InputDataUI.

```swift
LoomScreens.present("stars.purchase", context: context, state: ["amount": .int(amount)], source: .element("buy", in: loomView), onResult: { result in … }, onClose: { … })
LoomScreens.present("sheet.id", environment: environment, for: window, style: .alert)
LoomScreens.present(controller, for: window, style: .overlay, source: .region { region })
```

- The default `.sheet` slides up from the bottom. Other motions are `.alert`, `.fade`, `.scale(from: rect)`, `.background` and `.immediate`. Use `.overlay` or `.alert.overlaid` to stay above other modals. Set `meta fullScreen = true` in the document to fill the window.
- The default source is the clicked control or the source supplied by `ModalMorphContextSource.withSource`. Use `.element(id, in: loomView)`, `.region { region }` or `.snapshot(snapshot)` for an explicit morph.
- Pass `onResult` and `onClose` to `present(id, …)` or when creating the screen with `make`, `controller` or `modal`. The document sends a result with `ui.done(value)`. The screen calls `onClose` once after dismissal.
- `LoomModalSheet` opens `modal.chrome` with `LoomApp.open(document:in:)` over the window and puts the screen's view in it. The engine keeps the stack of sheets, their keys and focus. The `modal.chrome` document and skin contracts supply the box, header, buttons, dim, corners and shadow. `LoomScreenModal` binds screen state to the chrome and hosts pushed pages.
- `LoomScreens.make`, `controller` and `open` return a `LoomPresentable?`. Use `LoomScreens.modal` for a `ModalPresentable?` or `present(id, …)` to also show it. `present(controller, for:)` accepts modal content and navigation boxes. It returns whether presentation started and accepts `replacesSameClass:` and `ordersFront:`.
- Query the stack with `LoomModals.has(in:)`, `controllers(in:)`, `top(in:)`, `find(_:above:)` or `blocksContent(in:)`. Observe `LoomModals.stackDidChange`. Use `LoomModals.close(T.self)` or `LoomModals.closeAll(in: window)` for dismissal.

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
| Empty and loading states | `FillScreen(bottom: 0) { EmptyState(text:, header:, icon:) }`, `SearchEmpty(query:)`, `LoadingState()`, `ShimmerBlock` |
| Sticker header | `StickerHeader(source: "frames:app.x:loop", text:)` |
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

## Library code

A library only reads raw data and runs side effects; the document formats, sorts, filters and decides. Write each function through its typed binding, never `implementAction("lib.fn") { args, call in … }` with `args[i]` guards:

```swift
libraries.bind.archive.settings { emit in store.subscribe(emit.update) }
libraries.bind.archive.set { key, on, _ in store.set(key, on) }
libraries.bind.members.remove { id, _ in removeMember(id) }
libraries.bind.example.peer { id, emit in emit.observe(context.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: id))) { peer in peer.map(record) ?? .null } }
libraries.bind.example.save { title, call in call.complete(context.engine.peers.updatePeerTitle(peerId: peerId, title: title)) }
```

- `python3 -B tools/loom-bindings gen` writes `LoomBindings+<Target>.generated.swift` for every target that writes `bind.<library>`, from `TelegramLibraries.json`; CI runs `--check`, so regenerate and commit it with the declaration. Closures get the declared parameters decoded, the call (actions, async) or a `LoomEmit` (sources) last; a call whose arguments don't decode never reaches the closure.
- Types come from the function's `parameterTypes`: `string`, `bool`, `int`, `int32`, `int64`, `number` (Double), `record`, `list`, `peerId` (the packed decimal id as a `PeerId`), `[T]`, and `T?`; a missing type or `any` is a raw `Value`, and the last `optional` parameters are optionals.
- Return anything `LoomValueConvertible` (`String`, `Bool`, `Int`, `Double`, `PeerId`, arrays, `[String: T]`, optionals, `Value`), or make a record struct `LoomEncodableRecord` (Encodable, keys as written). `emit(x)`, `call.reply(x)` and pure results take them as they are.
- Engine signals: `emit.observe(signal) { value in … }` delivers on the main queue and returns the cancel; `call.complete(signal, value:)` answers an async call.
- Don't re-implement app-wide functions per screen: the document calls `account.config(key)`, `account.isPremium()`, `app.fullDate(seconds)`, `navigate.premium`, `navigate.peer`, `navigate.url`, `navigate.link`, `ui.copy`, `ui.share` and `ui.toast` directly (`loom docs libraries`).
- Converting old code: `python3 -B tools/loom-bindings-codemod <files>` rewrites the implementations whose `args` uses it understands, records the inferred `parameterTypes`, and leaves the rest; run `tools/loom-bindings gen` after it.

## Mistakes reviewers keep fixing

Visual mistakes (layout, motion, glass, colours) are in [design/guidelines.md](../design/guidelines.md#5-anti-patterns) with fixes; this list covers structure.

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
