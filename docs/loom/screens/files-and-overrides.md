# Screen files, bundles and overrides

> The engine parts of this page are mirrored to the engine repo as [docs/overrides.md](https://github.com/TelegramMessenger/Loom/blob/main/docs/overrides.md). Edit them there first, then copy the change here. The Telegram parts (screen files, the build plugin, bundling, the Keychain key and opening files from a chat) live only here.

## Files

- **One screen = one file:** `packages/<Package>/Sources/<Package>/Loom/<area>.<screen>.loom`. The id (`settings.archive`) is the file name.
- **Compiled form:** a build product. The target excludes the folder (`exclude: ["Loom"]`) and uses `plugins: [.plugin(name: "LoomScreensPlugin", package: "LoomTelegram")]`; at build time `loom-screens` copies the folder and writes `<id>.loomb` next to every screen with the Telegram prelude, recompiling only the screens whose source, imported modules, prelude or compiler changed. Only the `.loom` is committed.
- **Checks:** a screen that does not compile fails the build; `tools/loom/compile-screens.sh` compiles every folder into a scratch folder without an app build, and `BundledDepthTests` builds them all and decodes the results with the bundled limits.
- **Bundling:** the app finds the folder in `<Package>_<Package>.bundle/Contents/Resources/Loom/`. Debug builds carry the sources and the bytecode. CI release builds carry only the bytecode: `buildbox/loom-strip-sources.py` removes every `.loom` and `.mock.json` there after the archive, and `verify-build.sh` fails a build that still has one. The sources of each published build are in its baseline archive in the updates channel. Release code never reads a screen's `.loom` except the developer editor, which reads the bundle's sources when they are there and the build's signed baseline otherwise ([Downloaded updates](#downloaded-updates)); `LoomScreenCatalog` lists screens by their `.loomb`.

## Loading

`LoomScreenSource.bundled(id:bundle:)` loads the `.loomb`, so nothing compiles at runtime. The `.loom` source is read only to write the override template. Precedence: a Debug override, then a downloaded update, then the bundled screen.

## Downloaded updates

Telegram fixes screens between app builds through the `loom_macos` channel. CI publishes; `packages/LoomUpdates` downloads, checks and installs; `LoomDownloadedScreens` in InputDataUI serves the result. The trust rules are in the [security model](../engine/security.md#downloaded-first-party-screens-telegram).

- **What ships.** Every CI app build publishes its baseline: the sources of all screens, the SHA-256 of every bundled `.loomb`, and the build's Loom ABI (`TGLoomABI` in Info.plist, from `buildbox/loom-publish.py stamp`). A later update holds only the screens whose compiled bytes differ from that baseline, so the archive is small and unchanged screens keep coming from the bundle. An update never adds a screen the build doesn't have.
- **When.** A push to `beta` whose only changes since the last publish are edits of existing `.loom` screens (or the prelude) and no build-number bump skips the app build and publishes an update for the newest published build (`ship-gate.py` app `loom`, job `beta-loom`). `Deploy: loom` or `DEPLOY_APPS=loom` forces one. CI refuses an update whose ABI differs from the build's ("this change needs a new app build"), or whose screens use strings the build doesn't have.
- **The channel.** Every flavour (beta, stable, appstore, alpha) has its own files in the one channel, so their versions never mix:
  - `loom-<flavour>-<build>-sources.zip`: the baseline of an app build.
  - `loom-<flavour>-<build>-r<revision>.zip`: an update, and `loom-<flavour>-<build>-r<revision>-sources.zip`, the sources it was compiled from.
  - `loom-index-<flavour>.json`: the flavour's signed index, captioned `#loomindex_<flavour>`. It names its `flavour`, carries a growing `sequence`, and lists only that flavour's builds; the archives are captioned `#loom_<flavour>`.
  - The publisher keeps each flavour's state in `~/telegram-ship-state/<project>/loom/<flavour>/`, so publishing one flavour never changes another's index.
  - For builds older than per-flavour indexes, which read only the channel's last message, each publish ends with the combined `loom-index.json` of every flavour this machine knows. `LOOM_PUBLISH_LEGACY_INDEX=0` stops it once those builds are gone.
- **In the app.** On launch, after login, every 30 minutes and when the app becomes active after 30 minutes, the updater looks up the newest `loom-index-<flavour>.json` of its own flavour with the active account: a search for the `#loomindex_<flavour>` tag among the channel's files, then the newest 100 files if the search finds none. Only a file of that exact name and at most 1 MB is downloaded. An index that names another flavour, lists another flavour's build, or has a lower `sequence` than one already read is refused. The updater downloads a newer revision for its own flavour, build and ABI, checks it, and switches `Application Support/Telegram Loom Updates/<flavour>/<build>/<revision>/` atomically. Open screens reload in place and keep their state, like overrides. Older revisions and other builds are deleted. Nothing happens before login: the bundled screens are the baseline.
- **Status.** Settings > Developer shows the installed revision and any screen that fell back to the bundle; the reasons also go to the log (`Loom update: <id> falls back to the app's screen: …`).
- **Sources for the editor.** When the bundle has no `.loom` sources, Loom Developer's Screens section fetches the build's baseline on demand (`LoomBaselineSources` in LoomUpdates, wired in `LoomUpdatesInstall.swift`):
  - It reads the signed index, takes the `baseline` entry for its flavour, build and ABI, downloads that message, and checks the size, the SHA-256 and the Ed25519 signature with the app-update key.
  - It keeps the archive and its signature in `Application Support/Telegram Loom Sources/<flavour>/<build>/` and unpacks only the screen folders' `.loom` and `.mock.json` files into `sources/` there. `.test.loom`, `.mock.loom` and the prelude stay packed, so nothing in them is parsed or compiled in the app. Every open checks the kept archive's signature again and unpacks it afresh. Other builds' folders are deleted.
  - Each listed screen is a bundled `.loomb` with a source in the same package. A screen whose bundled `.loomb` is not the SHA-256 the baseline recorded is marked "source differs from this build", and one served by a downloaded update is marked as updated.
  - The index entry of an update lists its signed sources (`update.sources`). `LoomBaselineSources.sources(served:)` also fetches them, keeps them next to the baseline (`revision.zip`, `revision-sources/`) and gives a screen served by an update the source whose compiled SHA-256 is the served one. A screen served from a revision without published sources has no source.
  - The sources compile only in LoomCompileService, at app trust like the bundled screens. Saving writes a signed override to the Release override folder.
- **Debug.** Builds without the CI stamp take no updates. `TG_LOOM_UPDATES=1` turns the updater on in Debug, with `TG_LOOM_UPDATES_ABI`, `_FLAVOUR`, `_BUILD`, `_KEY` and `_CHANNEL` to point it at a test channel and key.

## The contract

The `state` slots a screen declares are its contract with the host:
- the host sets them with `controller.set(...)`;
- events come back through `onEvent`.

An override, or any future server-sent screen, must declare every slot of the bundled screen. Otherwise it is rejected and the bundled screen is shown.

## Overrides and live reload

Debug builds read `~/Library/Application Support/Telegram Loom Screens/<id>.loom` at user trust. Release builds read `~/Library/Application Support/Telegram Loom Customizations/<flavour>/<id>.loom` (`TGLoomFlavour`: beta, stable, appstore, alpha), also at user trust and only with a valid signature. The explicit `TG_LOOM_OVERRIDES` directory is app-trusted debug and parity input. See the [security model](../engine/security.md).
- The bundled source is written next to it as `<id>.default.loom` to start from, only when it differs from what is there.
- One `LoomOverrideWatcher` per folder (LoomUI) watches it for the whole app; there is no per-view watcher or polling. Every `LoomScreenController` subscribes to its id when it is created, so pushed screens, modals, popovers, embedded pages and chromes (the main tab bar) all reload, loaded or not, in a navigation stack or not.
- The watcher ignores `*.default.loom`, coalesces bursts of events (150 ms) and compares file contents, so only changed overrides notify their screens; a `components.loom` change reaches every screen.
- Overrides compile off the main thread into a cache keyed by the file's bytes, the prelude and the trust (`LoomScreenResolver.cache`). The watcher compiles every override present at launch in the background, so opening a screen whose override did not change compiles nothing. A screen applies a new document on the main thread, keeping state. An edit that fails to compile or is rejected (`rejectedOverride`) keeps the document the screen shows; deleting the override brings back the bundled screen.
- In Release the folder holds the changes Dictator makes to Telegram's own screens (`loom_write_screen`, undone with `loom_revert_screen`) and editor saves. Every file there is written and signed by the app; there is no `.default.loom`, because Release ships no sources.
- Locked screens never take an override, in any build except the app-trusted debug folder: `LoomScreenResolver.lockedScreen` (set at launch from `LocalAgentActionDispatcher.isLockedScreen`: sign-in, passcode, proxy, recovery, app update, privacy and security settings, payments, Stars purchase, wallet) hides their files and refuses writes, and a bundled screen with `meta sensitive = true` ignores any override.
- The window layout (`main.split` meta) follows the override live through `MainSplitLoomLayout.observe`.

## Dictator changes to Telegram's screens

The agent's `loom_*` tools run in the app through `LoomAgentScreens` (`LocalAgentHooksInstall.swift`), a `LoomDirectoryHost` on the override folder above.
- Sources: Debug reads the bundled `.loom` files; Release downloads the build's signed baseline (`LoomBaselineSources`, below) the first time a tool needs a screen, on the agent's thread, and lists only screens whose source matches the build. A screen a channel update replaced gets the source of that revision, fetched again when the served revision changes; versioned changes are merged onto it the same way. Locked screens are not listed, so they can't be read or written.
- `loom_check` and `loom_render` compile in LoomCompileService and run without asking; `loom_write_screen` checks the source and the screen's state contract, asks the user once and writes a signed override; `loom_revert_screen` asks and removes it. `loom_write_components` and `loom_demo` stay developer-only.
- An override written for one build is rejected by a later build whose screen contract changed, and the bundled screen is shown.

## Versioned changes

- **Record.** With `LoomScreenResolver.versioning` set (`LoomScreenVersions.install` in `LoomUpdatesInstall.swift`), every override write also writes `<id>.loom.record`, signed like the override: the base it was made against (flavour, app build, Loom revision, ABI, and the SHA-256 of the channel's downloaded screen, empty for the app's own), the SHA-256 of the base source and of the override bytes, the user's request, a unified diff from the base source to the override, dates and a state (`current`, `reapplied`, `pending`, `failed`). Old overrides without a record have an unknown base.
- **Never stale.** `resolve(id:bundled:)` shows an override only when its record verifies, matches the override's bytes, is `current` or `reapplied`, and its base is the screen served now (`versionProblem(id:data:)`). A channel revision that changes the screen, an app update or an ABI change hides the copy at once; locked and sensitive screens stay as before.
- **Re-apply.** `LoomOverrideReconciler` runs off the main thread at launch, when the account is ready and on every channel revision switch. For each stale override it rebuilds the old base from the diff, runs a line 3-way merge (`LoomTextMerge`, touching changes count as conflicts) onto the new base source, and checks the result with `validate(id:source:bundled:)`, the same compile, library and contract checks the resolver applies. A clean result is written with a new record (`reapplied`); anything else leaves the new screen shown and marks the record `pending` with the reason.
- **Redo.** `LoomAgentRedo` starts one Dictator background task (`POST /v1/tasks/start`) for pending changes whose new source is available. Dictator reads them with `loom_pending_changes`, redoes each from the request on the new screen and installs it with `loom_write_screen`, which skips the confirmation for a pending redo; a redo it can't do is marked `failed`, and the task's report is the one quiet note in the assistant chat. `loom_version` reports the running versions and each change's state.
- **Channel revisions.** Update archives carry only compiled screens, so a screen the channel replaced has no new base source on the device: its change stays `pending` (new screen shown) until the channel goes back to the app's screen or the next app build, and Dictator can't change such a screen meanwhile.

## Signed overrides

- **Sidecars.** The app signs every override it writes: the editor's Save, the in-app agent tools, and later user customisation. Each file gets a `<file>.sig` sidecar. It holds HMAC-SHA256 over the file name (id and extension) and the file's exact bytes. This covers `<id>.loom` and `components.loom`. A signature gives no permission to load an external `.loomb`.
- **Key.** One key per install, kept in the app's Keychain item (`org.telegram.loom.override-key.v1`, the database device key helper). The app reads it only when an override exists or when it writes one. Bundled screens, labs, `swift test` and loomc never touch the Keychain.
- **Strict mode.** Signatures are required outside Debug, and in Debug with `TG_LOOM_SIGNED_OVERRIDES=1`. An unsigned file, a changed file, a signature copied to another screen, or a missing key is rejected (`rejectedOverride`), and the bundled screen is shown. No other process can swap the UI.
- **Debug default.** Unsigned files are accepted, so hand edits and `loomc tool loom_write_screen` keep working. The editor title says "unsigned override" for them.
- **API.** `LoomScreenResolver` writes overrides through `writeOverride(id:source:request:baseSource:state:)`, `removeOverride(id:)` (which also removes the record) and `writeComponents(_:)`; `writeOverride(id:binary:)` always throws, since only `.loom` source is accepted. A writer without a key drops any stale signature. `signature(of:)` tells signed, unsigned, mismatch and no key apart.

## Opening files from a chat (Debug)

Clicking a `.loom` or `.loomb` document in a chat opens it in a Loom window, with the app's context and the prelude (`LoomDebugPreview.swift`).
