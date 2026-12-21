# Desktop skin

The Desktop skin makes Telegram for macOS look and behave like Telegram Desktop (tdesktop). Telegram Desktop is the reference for every component in it.

## Fixing or changing the skin

1. Open the same screen in Telegram Desktop and in our app, in the same state and at the same window size.
2. Change the skin's components (`components/`), tokens (`style.json`) or palette, not the core `.loom` documents. If a difference can't be expressed through an existing contract or token, extend the contract as AGENTS.md says.
3. Preview it live: run `python3 -B skins/pack.py skins/tdesktop --watch` and take `tools/tgdev/tgdev shot --window <id> -o <file>.png`. Check both day and night.
4. Before the commit, run `tools/loom/loom skin-check skins/tdesktop`. Make sure `tools/tgdev/tgdev screens` reports the skin as `applied` on the screen you changed.

## What every skin commit and pull request says

- **The commit message** names the screen and states the difference from Telegram Desktop that the change removes, for example "the details table had a filled radius-20 frame; Telegram Desktop uses a radius-8 frame with a highlighted label column".
- **The pull request** adds three screenshots of the same scenario: Telegram Desktop, ours before and ours after. It also says what now matches and what still differs on purpose, with a reason for each difference.
