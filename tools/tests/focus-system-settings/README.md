# System Settings Focus editor integration

The separate `Focus System Settings UI (macOS)` PR check runs XCTest against the
real `com.apple.systempreferences` application on a disposable GitHub-hosted Mac.
It opens Focus → Do Not Disturb → Add Filter → Telegram Focus CI and exercises
account, folder and chat selection/search, locked access and unlock recovery.
Each picker is tested independently with its results visible while the host locks.
A separate case locks the host while all three selected values are visible in
the editor. A retained fixture name or ID fails the corresponding test.

The persistence case creates a uniquely named custom Focus on the disposable
runner, saves a filter with all three selections and checks the saved summary
when the fixture locks. It then quits System Settings, unlocks the fixture,
reopens that same Focus and checks the selected values. The custom Focus is
discarded with the runner. The other cases dismiss their editors without saving.

Telegram can refuse new queries and redact display representations it supplies
after locking. System Settings owns any labels it has already rendered. On
macOS 26 the open chat picker has retained those labels after the host locked.
Apple documents Focus app-context invalidation for system behavior such as
notification filtering. We found no public API for withdrawing labels from an
open Focus editor. The tests keep checking this boundary on the runner's OS.

The fixture host embeds the production FocusIntents extension built from the
production target. Its storage, admission, queries, entity displays and intent
implementation are unchanged. The host seeds synthetic data and controls the
production live permit through two test buttons; it does not log in to Telegram.

The generated project uses separate bundle IDs and the real test App Group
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
