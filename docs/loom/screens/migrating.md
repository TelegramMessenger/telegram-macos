# Moving a remaining legacy screen to Loom

`InputDataController` and `GeneralRows` are gone, and chat history and profile rows are `HostedRows` models. The legacy `TableView`, `TableRowItem` and `TableRowView` are deleted; what is left are the native views that Loom still hosts and the navigation chrome around Loom hosts. Moving one means writing a Loom screen that behaves and looks exactly like the old one, then deleting the old code.

## 1. Read the old screen

- List every row kind and state the screen can show (empty, loading, error, selection, editing), every action, and every signal it subscribes to.
- Map each row to a prelude component with the [cheat sheet](cheatsheet.md) "Need → component" table and `loom docs prelude`. If a row kind is missing, add a component to `packages/LoomTelegram/Sources/LoomTelegram/Resources/prelude.loom` and verify it in package snapshot tests and in an isolated Debug app (`TG_ISOLATED_PROFILE=<name>`) with `tools/tgdev/tgdev shot`.
- Write down legacy bugs you will not copy. Never "fix" legacy layout to match Loom, and never copy a legacy bug into Loom.

## 2. Write the screen

- The document goes in `packages/<Package>/Sources/<Package>/Loom/<area>.<screen>.loom` ([START_HERE §5](../../START_HERE.md#5-creating-a-new-screen)). Logic lives in the file and its library: rows act through `.onTap`, `on open(id)` and `ui.confirm(…)`, and live data comes from `state x = … from library.source()`.
- Keep the business logic (signals, engine calls, analytics) in a per-screen `<Feature>LoomLibrary.swift`: sources for data, actions for effects, pure functions for Swift-only formatting. Declare new functions in `TelegramLibraries.json`.
- Strings come from `l10n("Key")`, colours from theme tokens, images from `loomNamedImages` in `LoomUIInstall.swift`. Never use `theme` or the string accessors in a document.
- Settings search: the host passes the row id as `state focus`, and the screen runs `on appear() { if focus != "" { ui.reveal(focus) } }` with `.id(…)` on that row.
- Context menus: every `Row` and `SwitchRow` emits `menu` with its id on right click. Build the items in the document and call `ui.menu("event", items)`.
- Tab pages inside another scroll (peer-info media tabs, storage usage tabs): set `isEmbeddedPage = true` on the `LoomScreenController` (see `PremiumBoardingFeaturesController`, `InputContextLoomHost`). Give the screen a clear background and load more in `on scrollEnd()`.

## 3. Write the host

- Register the id with `LoomScreenRegistry` in the package's `*LoomScreens.swift` ([registry.md](registry.md)), or call `LoomScreens.make(.bundled(id:bundle: .module), …, libraries:)`. Return the controller from the existing hook or factory, and update the callers: the result is optional.
- The package needs `.product(name: "LoomCore", package: "Loom")` (plus `LoomUI`/`LoomTelegram` when it uses their types) and the `LoomScreensPlugin` build step. A package that also needs LoomNative depends on `SharedCore` (`tools/lint-deps` checks it).

## 4. Prove it

1. A flow test that asserts every legacy behaviour the screen keeps; its first lines list them ([START_HERE §7](../../START_HERE.md#7-testing)).
2. Pixels: shots of every state in the day and night themes (`loom shot --all`, `tools/tgdev/tgdev shot` against an isolated Debug app with `TG_ISOLATED_PROFILE=<name>`, or package snapshot tests).
3. Speed and memory: measure in Release, never slower or heavier ([START_HERE §8](../../START_HERE.md#8-performance-rules)).
4. Leaks: the screen and its library are freed when it closes (verify with `leaks <pid>` on an isolated run).

## 5. Finish

- Delete the legacy controller, its row items and any hooks only they used. Deleting legacy code is always allowed; first grep `.loom` files, tools and tests for every name you delete (objects with side effects in `init`/`deinit` are not dead).
- Run `testcache --compile-screens` and `--affected`, `lint-hosts.py`, `python3 -B tools/lint-deps` and `tools/l10n gen --check`, then land through push-worktree ([START_HERE §11](../../START_HERE.md#11-landing)).
