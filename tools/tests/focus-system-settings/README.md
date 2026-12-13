# System Settings Focus editor integration

The separate `Focus System Settings UI (macOS)` PR check runs XCTest against the
real `com.apple.systempreferences` application on a disposable GitHub-hosted Mac.
It opens Focus → Do Not Disturb → Add Filter → Telegram Focus CI and exercises
account, folder and chat selection/search, locked access and unlock recovery.
Each picker is tested independently with its results visible while the host locks.
A separate case locks the host while all three selected values are present in
the editor. A retained fixture name or ID fails the corresponding test.

Three cases each create a uniquely named custom Focus and save all three selections.
One quits System Settings, locks and unlocks the fixture, then reopens the same
Focus and verifies its selected values. Another reopens the saved filter while
locked and checks that each parameter retains one selection without showing
names or IDs. It quits System Settings again, unlocks the fixture and checks
that all three names return without reselecting anything. The third keeps the
saved summary open while the fixture locks. After ten seconds it checks the
window's accessibility snapshot for the filter row and for disclosed names or
IDs. The custom Focuses are discarded with the runner. Other cases dismiss
their editors without saving.

Telegram can refuse new queries and redact display representations it supplies
after locking. System Settings owns any labels it has already rendered.
Apple documents Focus app-context invalidation for system behavior such as
notification filtering. We found no public API for withdrawing labels from an
open Focus editor. The tests keep checking this boundary on the runner's OS.

On macOS 26.7.2 with Xcode 26.6, three of eight cases passed. Unlocked
selection/search and unlock recovery worked. The saved summary contained no
fixture name or ID ten seconds after locking. All three open pickers and the
open editor with existing selections retained fixture data after locking.

The persistence case saved the filter, restarted System Settings and reopened
the same filter after unlocking the host. Each parameter reported one selected
item, but the accessibility tree contained three empty rows. The screenshot
confirmed a blank account row. At that point App Intents logged a query
retrieval failure and unregistered entity identifiers while the extension's
connection to `com.apple.linkd.autoShortcut` was interrupted. The log redacts
the identifiers. It leaves the cause of the registration failure and the
contents of the saved identifiers undetermined. Repeating this case with a
distribution-signed app would distinguish behavior of that build from the
ad-hoc fixture.
[Workflow run 46190283811](https://github.com/zkelo/telegram-macos/actions/runs/46190283811)

The fixture host embeds the production FocusIntents extension built from the
production target. Its storage, admission, queries, entity displays and intent
implementation are unchanged. The host seeds synthetic data and controls the
production live permit through two test buttons; it does not log in to Telegram.

The default project uses separate bundle IDs and the real test App Group
`group.org.telegram.FocusSettingsCI`. Both targets are ad-hoc signed. The tests
handle only fixture-specific App Group access consent prompts. No production
signing credentials or real Telegram data are used. This verifies consent-based
App Group integration, not Telegram's distribution provisioning, actual passcode
UI, complete application build or notification delivery.

`run.py` refuses to operate outside GitHub-hosted runners. It never changes the
local machine's accessibility or privacy permissions. `build.py --output <path>`
is build-only and can be used locally without opening any application.

Failures to build, obtain access, discover the extension, navigate the editor or
satisfy an assertion fail the job. Tests are not silently skipped. Every run
uploads logs and an `.xcresult` bundle with screenshots and accessibility trees
for seven days; these show whether a failure is in setup, UI navigation or the
actual behavior being tested. Existing native unit/regression jobs remain
independent.

If the persistence test reaches the reopen step, `restore-registration.log`
collects linkd and sandbox messages from two seconds before the click through
25 seconds after it. Entries must identify the synthetic app by bundle ID,
host name or a process ID observed for the fixture during that interval.
macOS may redact or omit daemon messages.

## Reopen a filter with a development signature

On a test Mac with an existing Apple Development identity, supply your team ID
and a unique test bundle prefix. Use a fresh output directory and a separate
macOS test account with Focus syncing disabled.

```sh
python3 tools/tests/focus-system-settings/build.py --output /tmp/focus-signed \
  --team-id ABCDE12345 --bundle-prefix com.example.sandbox
```

This builds the host and extension only. It checks both signatures for the
requested team and verifies that both products use the isolated App Group
`ABCDE12345.com.example.sandbox.FocusSettingsCI`. The app ID ends in
`.FocusSettingsCI` and the extension adds `.FocusIntents`. The command does
not install the fixture, run XCTest, or request provisioning updates. PR
checks continue to use ad-hoc signing.

1. Move the app printed in `manifest.json` to the test account's Applications
   folder and open it. Click **Unlock**.
2. In System Settings → Focus, create a temporary Focus and add **Telegram Focus
   CI**. Select the sample account, folder and chat, then save the filter.
3. Quit System Settings. Click **Lock**, then **Unlock** in the fixture. Reopen
   the same filter. Check that all three selected names appear, including
   **Focus CI Chat**. A count of one with a blank label is a failure.
4. Quit System Settings again, lock the fixture and reopen the saved filter.
   Check for hidden names and IDs, then unlock and reopen without reselecting
   anything. Verify all three names return. Remove the temporary Focus.

This isolates the effect of a missing team identifier on query registration.
It does not verify Telegram's distribution signature or provisioning.
