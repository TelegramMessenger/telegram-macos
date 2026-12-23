---
description: Add a setting or toggle to a Settings page
argument-hint: "<setting and page>"
---
# Add a setting

$ARGUMENTS

1. Read [AGENTS.md](../../AGENTS.md) and [START_HERE §4](../../docs/START_HERE.md#4-fixing-a-ui-bug). Run `tools/tgdocs/tgdocs how "add a setting or a toggle"`. Locate the page with `tools/tgdocs/tgdocs where "Check Spelling While Typing"`, substituting a nearby row title.
2. Check the setting's scope, default and write path. Reuse an allow-listed `settings.get`/`settings.set` key or extend the backend as the recipe describes. Check server preferences through TelegramEngine.
3. Add the row to the Loom page using its skin contracts. Follow the existing toggle handler, localize the title and update settings search where appropriate. Check the initial value and that it persists after reopening.
4. Review day and night shots live. Follow [§7](../../docs/START_HERE.md#7-testing) for backend or binding tests and run `tools/tgprecommit`.
