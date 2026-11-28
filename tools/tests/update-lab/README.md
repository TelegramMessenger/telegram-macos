# Sparkle migration lab

The candidate is the production `SPUUpdaterDelegate` / `SPUUserDriver` adapter,
compiled from `Telegram-Mac/updater/AppUpdateViewController.swift`. The baseline
is the unchanged Sparkle 1.21 updater and delta helper from
`26d71f5c616310db003d87b8ee555fa431c4fd0f`. Telegram itself is never built.

The workspace and lab use `core-xprojects/Sparkle2/Sparkle.xcodeproj`, generated
by `buildbox/sparkle2/project.py` from the pinned 29f66d76 fork. The project
maps both basename and directory-qualified references to generated adapters.
`test_production.py` follows the production targets' compile-source entries and
checks that each adapter is generated before compilation in that target.
The project
retains Autoupdate and Updater.app and does not embed XPC services. Its installer
adapter compiles the production `UpdateArchive` declaration into Autoupdate;
full archives retain the held-descriptor checks, and custom deltas invoke the
installed TelegramUpdateDelta helper. It repeats extracted-bundle checks before
final installation. No submodule files or metadata are changed.

Run unsigned checks with a framework built from this project:

```sh
export SPARKLE2_FRAMEWORK=/absolute/path/to/Build/Products/Release/Sparkle.framework
python3 -m unittest discover -s tools/tests/update-lab
python3 tools/tests/update-lab/selection.py
python3 tools/tests/update-lab/measure_feed.py
python3 tools/tests/updater-source-change/run.py
```

The night driver runs signed acceptance:

```sh
export IMAGE_LAB_SIGN_IDENTITY='signing identity'
tools/tests/sparkle2-lab/signed-run.sh /absolute/path/to/empty-output
```

Both signed entry points take exactly one output directory. The wrapper execs
`tools/tests/update-lab/signed-run.sh`. Set `SPARKLE1_FRAMEWORK` if the legacy
framework is not available in DerivedData. Set `UPDATE_LAB_DEPLOY` to override
the default sibling `deploy-sparkle2` checkout. An xz version supporting the
ARM64 filter is required.

The signed runner builds its candidate framework with signing disabled and
then signs copied frameworks, nested helpers, fixture apps, and harnesses with
`IMAGE_LAB_SIGN_IDENTITY`. Its build uses macOS 12 because the installed Xcode
SDK does not build 10.13 targets; old-OS selection tests do not establish native
10.13 runtime compatibility. `TELEGRAM_UPDATE_LAB=1` and Swift DEBUG enable
fixture environment forwarding into the installer only for this lab build.
Production defaults `TELEGRAM_UPDATE_LAB` to zero.

Random DSA and Ed25519 keys are generated in the output directory. No production
private key is required. The 32 paired scenarios cover architecture and BCJ
selection, Rosetta and old-OS fallback, the sandboxed delta helper, native-delta
stripping, archive/feed/signature tampering, designated requirements, forbidden
updates, minimum OS, downgrade/equal versions, staged refresh, install-on-quit,
relaunch, a rejected thin archive followed by universal fallback and quit, the channel transport, response filenames that omit archive extensions, and failed staged refresh without repeating the ready extraction. Every scenario launches and observes its target app before starting the harness; lifecycle acceptance requires a live target and ready-state evidence. Candidate feeds advertise HTTPS archives;
the DEBUG transport copies fixture archives into private directories under
`$TMPDIR/tg-updater` before redirecting the download.

Two additional installations embed real frameworks: 1.21 → 2.9.6 through DSA,
and 2.9.6 → 2.9.6 through EdDSA. `deploy_feed.py` builds the deploy checkout's
`versions` tool, invokes its `sign_update`, and gives the versions tool the test
Ed25519 key. The modern installation consumes that generated feed unchanged.
The legacy fixture substitutes its local archive URL and re-signs the feed for
local transport. Both target bundles contain Sparkle 2.9.6. Acceptance requires
observed client and installed framework versions, installer handoff, and—for
the modern transition—production-adapter and deploy-generation evidence.
`Sparkle2Main.swift` remains only a transport-test fixture; it cannot substitute
for the production adapter in signed acceptance.

`make.sh <empty-output>` creates fixtures. `run.sh <fixtures> <harness> <output>
[scenario ...]` runs selected scenarios. Unknown scenarios, timeouts, missing
results or runtime evidence, incorrect installed bundles, and exceeded budgets
return nonzero. The signed runner alternates baseline/candidate ordering within
the same run and keeps the existing limits: time ≤ baseline + 15% + 250 ms,
aggregate RSS ≤ baseline + 10% + 16 MiB. Both measurements continue after the
harness exits through target termination and confirmed installation. Migration
completion additionally runs the installed executable to observe Sparkle 2.9.6;
relaunch waits for the new app's launch record, and quit-only installation
includes a one-second observation window.

RSS sampling includes the harness, target, launchd installer and progress
processes, and their descendants, including the delta helper and extraction
tools. A discovered helper remains tracked if its parent exits. The sampler
uses full process arguments to associate launchd jobs with the fixture's bundle
identifier and excludes unrelated jobs already running before the scenario.
The budget uses the larger of the sampled simultaneous RSS sum and the harness's
`wait4` peak plus the maximum sampled companion RSS during the harness lifetime.
The target is sampled before launch, and the final unreaped-harness sample is
included conservatively. This is an upper envelope for the observed processes,
not an assertion that independently measured peaks were simultaneous. It keeps
a short-lived harness from disappearing between samples and undercounting its
overlap with the live target. Companion peaks first observed after the harness
was reaped do not get added to its historical peak. Sampling pauses 25 ms between process snapshots; shared resident
pages can be counted in more than one process and very short spikes can fall
between snapshots. Per-process peaks, the processes at the aggregate peak,
sample counts and maximum observed sampling gaps are saved in `stdout.metrics.json`
and `summary.json`. Process-list access failures and missing completion evidence
fail the run; they cannot fall back to a harness-only budget.

Every process snapshot also enumerates visible windows and records any owned by
the harness, target, installer, or tracked descendants. A window, missing window
observations, or unavailable window enumeration fails the signed gate. This needs
WindowServer access on the driver; unit tests inject window records without
requesting that access. The shared harness observes the same state signal used
by the update screen and Settings row. For ordinary, quit, relaunch and channel
updates, both implementations must deliver checking → downloading → extracting
→ ready → installing, with repeated progress updates collapsed. The baseline
updater implementation remains unchanged. The signed preflight also runs the
SPUStandard reference check, the privileged progress-request test, and the
fallback/quit lifecycle regression.

The shared `ValuePromise` stub delivers synchronously in subscriber registration
order, matching production. `StateDeliveryTests` checks delivery before return,
latest-state replay, duplicate suppression, disposal, reentrant installation and
the baseline's immediate exit after quit. These checks run in the signed
preflight without changing the required controller state sequence.

The production framework builds with `SPARKLE_BUILD_UI_BITS=0` and no UI resources.
Its external privileged agent retains process coordination and relaunching, with
a no-op progress delegate and no window controller. The installer adapter forces
the wire-level progress flag off even when Sparkle's ready reply requests UI.

`measure_feed.py` supplements installation measurements with 200 warmed samples
of the unchanged Sparkle 1 parser and authenticated Sparkle 2 parser using a test
key. It is a component benchmark, not proof of installation performance.

Signed execution is intentionally left to the night driver. The source and
unsigned checks alone do not prove launchd handoff, staged restoration,
10.13 Swift-runtime loading, or signed installation budgets.

Each production attempt gets separate installer and progress service names. Staged refresh retains the original installer until a newer update is ready. The installer requires an explicit handoff before replacing the target, including on termination. Relaunch is a separate choice. These changes require the generated framework and the app adapter to be built together; `test_lifecycle.py` and `test_installer_sessions.py` exercise reply ownership, late callbacks, namespaces and relaunch choices without code signing.
