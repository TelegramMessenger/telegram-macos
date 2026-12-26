---
description: Fix or redesign a Loom screen live
argument-hint: "<screen and change>"
---
# Fix or redesign a Loom screen

$ARGUMENTS

1. Read [AGENTS.md](../../AGENTS.md), [design guidelines](../../docs/loom/design/guidelines.md) and [snippets](../../docs/loom/design/snippets.md). Run `tools/loom/loom docs design` and `tools/tgdocs/tgdocs how "fix a UI bug in a Loom screen"`.
2. Use the same `TG_ISOLATED_PROFILE` for Debug and [Dev Inspector](../../docs/loom/tools/dev-inspector.md). Run `tools/loom/loom drive <screen-id>` first. Work by element id or role and text. Never click coordinates. Use screenshots only to judge appearance. Find the source with `tools/tgdocs/tgdocs where "<screen id>"`.
3. Edit the checkout document live. Compose skin contracts and semantic roles. For skin edits select the skin and keep `python3 -B skins/pack.py skins/<skin> --watch` running. For new English keys run `python3 -B tools/l10n gen`.
4. Replay the same `drive` steps. For visual changes check day and night shots against the design checklist. Skip builds, relaunches and tests for markup alone. Run `python3 -B tools/lint-loom-check --ci` once, before the commit.
5. Follow [START_HERE §5](../../docs/START_HERE.md#5-creating-a-new-screen) for missing contracts, Swift changes and pre-commit checks. For Desktop fixes include the [comparison screenshots](../../skins/tdesktop/README.md) in the pull request. Never commit generated skin archives or bytecode.
