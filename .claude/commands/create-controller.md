# Create a screen

`InputDataController`, `InputDataModalController` and `TemplateController.swift` have been removed. Every new screen, modal, panel and popover is a Loom document.

## User Request
$ARGUMENTS

---

1. Run `tools/tgdocs/tgdocs how "add a screen"` and follow the recipe. It points to [docs/START_HERE.md](../../docs/START_HERE.md) §5 (the walkthrough), [docs/loom/screens/cheatsheet.md](../../docs/loom/screens/cheatsheet.md) (components and patterns) and [docs/loom/design/README.md](../../docs/loom/design/README.md) (spacing, colours, modal anatomy).
2. Find the owning package with `tools/tgdocs/tgdocs modules <word>` and `tools/tgdocs/tgdocs module <Name>`; it lists the package's screens, libraries and the tests to copy.
3. In the package's `Loom/` folder, `loom new screen <area>.<name>` writes the document with its `.test.loom` and `.mock.json`.
4. App data goes through a library declared in `packages/LoomTelegram/Sources/LoomTelegram/TelegramLibraries.swift` and implemented in a per-screen `<Feature>LoomLibrary.swift`; the host only registers the id (`LoomScreenRegistry.register`) or calls `LoomScreens.make`.
5. Add strings to `Telegram-Mac/en.lproj/Localizable.strings` (UTF-16), run `python3 -B tools/l10n gen`, and add a flow test in `packages/LoomTelegram/Tests/LoomTelegramTests` (copy `FrozenAccountFlowTests.swift`).
