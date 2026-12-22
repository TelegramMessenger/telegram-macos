---
description: Localize Swift literals marked //TODOLANG
argument-hint: "[Swift paths]"
---
# Localize marked strings

$ARGUMENTS

1. Read [AGENTS.md](../../AGENTS.md) and run `tools/tgdocs/tgdocs how "add or change a string"`. Search the requested Swift files or use `git grep -n -C 2 '//TODOLANG' -- '*.swift'`. Inspect the receiving type. Flag sites that cannot take a runtime String.
2. Reuse an English key with the same meaning or follow the existing namespace. Preserve the UTF-16 BOM in `Telegram-Mac/en.lproj/Localizable.strings`. Match argument order and types (`%1$@` for text, `%2$d` for an integer in position two). Supply `_one` and `_other` for counts.
3. Replace only the marked literal and remove its resolved marker. Follow [LocalizationArchitecture.md](../../docs/swift/LocalizationArchitecture.md) for typed `L` names and plural counts. Keep presentation logic in Loom.
4. Run `python3 -B tools/l10n gen` and `python3 -B tools/l10n gen --check --check-translations`. Include changed `Strings+<Target>.swift` files. Run `tools/tgcheck --changed` for Swift and `tools/tgprecommit`. Report unresolved markers.
