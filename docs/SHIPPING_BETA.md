# Shipping a beta

A beta build starts when `beta` is pushed to `origin`. CI builds and publishes Telegram and Dictator separately, each only when something it is built from changed since its last successful publish (`buildbox/ship-gate.py`; the build machine records each publish in `~/telegram-ship-state`). Dictator is built from the `tools/agent-harness` submodule (TelegramMessenger/Dictator, with agent-desktop as its own submodule), the packages its `Package.swift` pulls in (TGUIKit and its dependencies), the widget-sandbox docs and `buildbox/harness*`; a moved `tools/agent-harness` gitlink counts when the Dictator commits it spans change anything outside `Tests/`, `.github/` and Dictator's root Markdown files, including an agent-desktop bump inside Dictator. Telegram is built from everything else except docs, root Markdown files, package `Tests/` and the labs in `tools/`, and the Dictator gitlink never builds it. `python3 -I buildbox/ship-gate.py plan` shows what a push would build compared with `origin/beta`.
1. Commit all pending work on `beta`, including any submodule bumps (`submodules/telegram-ios` carries the Rust engine). Dictator changes are commits in `tools/agent-harness`: push them to `main` of TelegramMessenger/Dictator first, then commit the moved gitlink with `git add -- tools/agent-harness`, so CI can fetch the commit the gitlink names
2. Merge the feature branches being shipped into `beta`, e.g. `git merge origin/sam/new-wallet`
3. When the push changes Telegram, bump the build number: increment `CFBundleVersion` in `Telegram-Mac/Info.plist` and `TelegramShare/Info.plist`, commit as `Bump the build number to <N>`, and give that commit a `Changelog:` section listing what testers will notice (the beta's "what's new" in the update window). A push that changes only Dictator needs no bump, and a bump alone doesn't make Telegram build; CI stops a Telegram build within seconds when its number is already published. Any commit since the last published Telegram build may carry a `Changelog:`; the deploy (`buildbox/beta-notes.py`) joins them, groups items under optional headings (`New:`, `Improved:`, `Fixed:`) and falls back to the generic text when there is none:
   ```
   Bump the build number to 283505

   Changelog:
   New:
   - Widgets draw in their own sandboxed process
   Fixed:
   - Dictator updates when macOS ran it from a temporary copy
   ```
   To replace earlier changelogs for this release, add `Changelog-Mode: replace` to the build-number bump commit. A single unheaded entry renders as plain text.
4. Before pushing, show the user the notes testers will see, exactly as the deploy builds them: `python3 -I buildbox/beta-notes.py .`, with `--since <commit>` when an earlier push skipped Telegram (the commit of the last Telegram build testers got; the beta job prints it as `ship-gate: telegram state`) (or say that there are none and the generic text will be used). Let the user add, remove or reword items, amend the bump commit's `Changelog:` to match, show the result again, and push only after the user confirms it.
5. `git push origin beta`

To build an app although nothing it is built from changed (a deploy-repo fix, a new toolchain on the build machine), put a `Deploy: telegram`, `Deploy: dictator` or `Deploy: all` line in any commit of the push; it holds until that app publishes. `Skip-Deploy: <apps>` on the pushed commit skips them for that push. For a single pipeline use `git push -o ci.variable=DEPLOY_APPS=dictator origin beta` (or `SKIP_APPS=telegram`), or the same variables in Run pipeline; they override the commit lines.

## Screen fixes without an app build

A push whose only changes since the last publish are edits of existing `.loom` screens (or the prelude), with no build-number bump, skips Telegram and publishes a Loom update for the newest published build (app `loom`, job `beta-loom`). Installed apps of that flavour pick it up within about 30 minutes and reload the screens in place; no `Changelog:` or bump is needed. `Deploy: loom` or `DEPLOY_APPS=loom` forces one. On `release`, `alpha` and `appstore`, run a pipeline with `SKIP_APPS=telegram DEPLOY_APPS=loom`. `LOOM_PUBLISH_DRY_RUN=1` prepares and signs everything and sends nothing.

The Loom job logs "this change needs a new app build" and exits with code 3 when the engine, library declarations or app's Loom context differ from the published build's, or when the screens use strings the build lacks. GitLab treats this exit code as an allowed failure. To ship those changes, bump the build number and run the full Telegram deploy, which publishes a matching Loom baseline. New screens, sensitive screens (`meta sensitive`) and `auth.*`, `passcode.*`, `proxy.*`, `recovery.*` and `settings.appupdate` always come from the app. How it works: [loom/screens/files-and-overrides.md](loom/screens/files-and-overrides.md#downloaded-updates).
