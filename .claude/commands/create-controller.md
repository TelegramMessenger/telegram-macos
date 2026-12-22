---
description: Create a Loom screen, modal, panel or popover
argument-hint: "<screen and behavior>"
---
# Create a screen

$ARGUMENTS

1. Read [AGENTS.md](../../AGENTS.md), [START_HERE §5](../../docs/START_HERE.md#5-creating-a-new-screen) and the [design guidelines](../../docs/loom/design/guidelines.md). Run `tools/tgdocs/tgdocs how "add a screen"`.
2. Find the owning package with `tools/tgdocs/tgdocs modules settings` and `tools/tgdocs/tgdocs module SettingsUI`, substituting your feature. Follow the recipe to run `loom new screen demo.send` in the package’s `Loom/` folder with your own ID. Replace the sample body and fixtures with real skin contracts, state, actions and localized strings.
3. Reuse `app.*` and shared sources first. For missing engine reads or effects follow `tools/tgdocs/tgdocs how "add a Loom library function"` for [TelegramLibraries.json](../../packages/LoomTelegram/Sources/LoomTelegram/Resources/TelegramLibraries.json) and generated typed bindings. Existing screen libraries can only shrink.
4. Declare `requires account` and the required slots in the header. Open it via `LoomScreens.open` in Swift or `ui.open`/`navigate.*` in Loom. Keep the host free of screen logic.
5. Follow [§4](../../docs/START_HERE.md#4-fixing-a-ui-bug) for live day and night shots and [§7](../../docs/START_HERE.md#7-testing) for binding or Swift tests. Run `tools/tgprecommit`.
