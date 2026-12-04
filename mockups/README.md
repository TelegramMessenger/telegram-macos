# Mockups

Debug-only design mockups. Drop `<name>.loom` here (optionally `<name>.json` with fake data and images), then `tools/tgdev/tgdev mock open <name>`. Saving the file reloads the open mockup in place.

Everything in this folder except this README and the `example*` files is git-ignored. See [docs/loom/tools/mockups.md](../docs/loom/tools/mockups.md).

## Examples and the kit

Start a new mockup by copying the closest example and building it from `example-kit.loom` (`import "./example-kit.loom"`) rather than writing layout from scratch.

| File | Shows |
|---|---|
| `example-kit.loom` | Shared blocks: `KitHero`, `KitTitle`, `KitSubtitle`, `KitList`, `KitIconRow`, `KitTable`/`KitTableRow`, `KitValue`, `KitAvatar`, `KitChip`, `KitIcon`, `KitDivider`, `KitLinkLine` |
| `example-list-modal.loom` | Modal with a title, a list of icon rows with subtitles, a header and a footer |
| `example-info-modal.loom` | Modal with a hero picture, a key/value table, a `…` menu and a primary button |
| `example-form-modal.loom` | Modal with a secure text field, a link line, a switch and a primary button |
| `example-hero-page.loom` | Page with a hero, a settings list and a destructive action |
| `example.loom` + `example.json` | Settings page driven by fake data |
| `example-modal.loom` | Minimal modal |

Layout rules the kit already follows: `VStack` centres its children unless it gets `alignment: .leading`; put `.padding` outside `.background().cornerRadius().clip()`; a modal title is `meta titleState` + a `state`, not `meta title`; `ui.menu("event", items)` takes the event name first.
