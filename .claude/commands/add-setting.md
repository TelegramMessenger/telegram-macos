---
description: Add a setting or toggle to a Settings page
argument-hint: <what the setting does and which page>
---
# Add a setting

## Request
$ARGUMENTS

---

1. Run `tools/tgdocs/tgdocs how "add a setting or a toggle"` and follow it step by step.
2. Find the page with `tgdocs where "<title of a row on that page>"` or `tgdocs module SettingsUI`, and its library with `tgdocs where <library>`.
3. Decide where the value lives: `FastSettings` for this Mac, the account's preferences in `InAppSettings` for synced values, or a server setting through TelegramCore. If iOS has the same setting, `tgdocs ios "<setting name>"` shows its key, default and storage.
4. Add the row, the field in the source's record and its default, the toggle handler, the string (UTF-16 append, `python3 -B tools/l10n gen`), and the settings-search entry when users would search for it.
5. Extend the page's flow test (the row exists, a tap calls the library with the id), then `tools/tgcheck --changed` and `tools/tgprecommit`.
