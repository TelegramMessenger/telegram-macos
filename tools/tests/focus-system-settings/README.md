# Focus in System Settings

These nine XCTest cases open the macOS Focus editor against a small test app
named **Telegram Focus CI**. Its buttons control the same catalog access session
the app uses. It embeds the real FocusIntents target, uses synthetic accounts,
folders and chats, and needs no Telegram login.

The cases exercise search, clearing a search, selection, locking with each picker
open, locking with selections visible, and unlocking. Three cases create temporary
Focus modes to check saved selections after reopening System Settings, redaction
while locked, recovery after unlocking and privacy of the saved summary.
Already displayed text may remain in System Settings after a lock. A retained
fixture name or ID, a blank restored label, or a skipped case fails the check.

## GitHub-hosted macOS runner

Use a fresh runner for the test. The PlatformMac package resolves Loom even
when the target links only MacExtensionServices. The extension build helper
reads the Xcode project and the app build number from this checkout.

```bash
git -c url.https://github.com/.insteadOf=git@github.com: submodule update --init --depth 1 -- packages/Loom
results="$RUNNER_TEMP/focus-system-settings"
python3 -B tools/tests/focus-system-settings/build.py --output "$results"
python3 -B tools/tests/focus-system-settings/run.py --output "$results"
```

The default build uses ad hoc signing and the test group
`group.org.telegram.FocusSettingsCI`. The driver runs only on GitHub-hosted Macs.
It installs the test app in the runner's Applications folder and registers it
before opening System Settings. Only prompts for the fixture's App Group receive
a response. The temporary Focus modes disappear with the runner.

Collect `*.log`, `*.json` and `SystemSettings.xcresult` from the results directory
even on failure. The result bundle includes screenshots and accessibility trees.
These tests cover the system editor. Testing a real account, Telegram's own
passcode screen and notification delivery requires the full signed app.

## Manual development build

On a separate macOS test account with Focus syncing disabled, initialize
`packages/Loom` as above. Supply an Apple Development team ID and a unique
bundle prefix. Run from the repository root.

```bash
results="$(mktemp -d)"
python3 -B tools/tests/focus-system-settings/build.py --output "$results" \
  --team-id ABCDE12345 --bundle-prefix com.example.sandbox
```

This builds the host and extension, checks their signatures and shared App
Group, and prints their paths. It does not install or launch either product.
The test host uses `com.example.sandbox.FocusSettingsCI` in this example.
The extension adds `.FocusIntents`.

1. Move the app printed in `manifest.json` to the test account's Applications
   folder. Open it and click **Unlock**.
2. In System Settings → Focus, create a temporary Focus and add **Telegram Focus
   CI**. Select the sample account, folder and chat, then save the filter.
3. Quit System Settings. Click **Lock**, then **Unlock** in the fixture. Reopen
   the same filter. Check that all three selected names appear, including
   **Focus CI Chat**.
4. Quit System Settings again, lock the fixture and reopen the saved filter.
   Check for hidden names and IDs, then unlock and reopen without reselecting
   anything. Verify all three names return. Remove the temporary Focus.
