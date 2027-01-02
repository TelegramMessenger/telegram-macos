# Live updates: what ships without an app build

Installed apps take Loom changes from the signed `loom_macos` channel ([files-and-overrides.md](../screens/files-and-overrides.md#downloaded-updates), [SHIPPING_BETA.md](../../SHIPPING_BETA.md#screen-fixes-without-an-app-build)). This page lists which changes ship that way and which still need a new app build and a relaunch.

## Ships as a Loom update

| Change | Paths | Notes |
|---|---|---|
| Edit of an existing screen or module | `packages/<Pkg>/Sources/<Pkg>/Loom/*.loom` | Every screen whose compiled bytes differ from the build's baseline. |
| Prelude and families | `packages/LoomTelegram/Sources/LoomTelegram/Resources/prelude.loom`, `families/*.loom` | They are compiled into every screen, so the changed screens ship. They are not ABI inputs. |
| New screen | a new `Loom/<id>.loom` | Builds stamped with `addedScreens` only. The manifest marks it `added`. It opens through `ui.open`, `LoomScreens.open(id)` or `ui.push` with no Swift registration. A `ui.push` page gets the calling screen's libraries. A `ui.open` screen gets the app-wide libraries. The app refuses to open it, and logs why, when it calls a function this build doesn't implement. Protected ids and `meta sensitive` screens never come from an update. |
| New module, `.test.loom`, `.mock.json` | `Loom/` folders | Modules are compiled into the screens that import them. Tests and mocks don't reach the app, and the ship gate no longer forces a build for them. |
| English strings for documents | `Telegram-Mac/en.lproj/Localizable.strings` | Builds stamped with `strings` only. The manifest's `strings` table holds two kinds of key that Loom screens use: keys the build lacks, and keys whose English changed. The ship gate allows only changes to keys that no Swift file names. The app shows the downloaded English while the key would otherwise show the bundled English. Translations come from the `macos` language pack as before, because lookups read the live pack. |

| Official skins | `skins/<id>/`, `skins/goldens/` | Builds stamped with `skins` only. The Loom job packs and signs every official skin (`skins/pack.py --official`, `sign-skins`). The update carries each skin whose package differs from the bundled one, as `skins/<id>.tgskin` with its official signature. Before the app serves a skin, it checks that signature and compiles the skin against this build's contracts in LoomCompileService (`TelegramSkins.validateDownloadedOfficial`). A skin that fails either check stays bundled, and the reason is logged. The bundled precompiled `.compiled` copy no longer matches the skin's digest, so the downloaded skin compiles in XPC and is cached like any other. Icon sets that a skin carries ship with it. Skins are Debug-only in Release today (`TelegramSkins.isAvailable`), so Release builds refuse them. |

`TGLoomUpdateFeatures` in Info.plist (written by `buildbox/loom-publish.py stamp`, recorded in the baseline) tells the publisher what a build accepts. For an older build, a new screen is skipped, and a push that holds only new screens exits with "this change needs a new app build". Missing strings refuse the update as before.

## Still needs an app build

- **Engine:** the `packages/Loom` pin, `LoomNative`, `LoomNativeShimmer` and `LoomAppKit` sources. They are ABI inputs (`ABI_ROOTS` in `buildbox/loom-publish.py`), so an update made after such a change is refused for older builds.
- **Host contract:** `packages/LoomTelegram/Sources/LoomTelegram` except the prelude, families and generated strings. This covers `TelegramLibraries.json` declarations, `contracts.json` and `SkinContracts.swift`. `LoomUIInstall.swift` and `TelegramLoomImages.swift` are ABI inputs too.
- **Library Swift:** any `<Feature>LoomLibrary.swift`, hook, host or registration. A new screen that needs a function no shipped library implements must wait for a build. Shared `app.*` helpers and generic engine access (`LoomTelegramAPI`, the `lib-framework` work) widen what new screens can call.
- **`contracts.json` and new prelude components for skins:** runtime skin compiles use the bundled contracts and the bundled prelude source. An update may change both only once the compile request can carry the update's signed contracts and prelude sources. Even then, the publisher must refuse any changed signature of an existing contract, and any new contract that the update's families don't implement.
- **App icons and images:** they live in the app's asset catalogs. Skin icon sets ship with the skin.
- **New library declarations:** an update may only add a declaration that maps to a shipped generic function (`app.*`, `LoomTelegramAPI`) with fixed arguments. Such a declaration would be marked `maps` in `TelegramLibraries.json`. The publisher would refuse any other change with "needs a new app build". The app would declare it at install with the generic function's kind and access (`LoomFunction.renamed`) and implement it by delegating. The typed bindings come from the farm's `lib-framework` task. Until those land, any change to `TelegramLibraries.json` changes the ABI and needs a build.
- **Protected and sensitive screens:** `auth.*`, `passcode.*`, `proxy.*`, `recovery.*`, `settings.appupdate` and every `meta sensitive` screen.
- **Deleted or renamed screens, and strings that Swift uses or that were removed.**

## How an update is applied

- **When:**
  - **Push:** after login, the app watches the channel as TelegramCore watches an open channel (`viewTracker.polledChannel`, `getChannelDifference` at the server's timeout). When a new post settles for 10 seconds, the app checks at once (`AppUpdateWatch`). The index is the last post of a publish, so installed apps take an update within about a minute.
  - **Fallback:** on launch, every 15 minutes, and when the app becomes active at least 5 minutes after the last check (`LoomUpdater.interval`, `idleInterval`).
  - Only builds that take updates watch the channel.
- **Checks:** the Ed25519 signature (the app-update key), the SHA-256 and the size against the signed index, and the flavour, build and ABI. Revisions only go up. Each screen must decode with the bundled limits and keep the bundled screen's state slots. Strings are bounded (`MAX_STRINGS`, `MAX_STRING_KEY`, `MAX_STRING_VALUE` in `rust/screen-updates`). The screens are CI-compiled at app trust. Everything else stays source-only and compiles in LoomCompileService ([security.md](../engine/security.md#downloaded-first-party-screens-telegram)).
- **Switch:** the revision is unpacked into a staging folder and renamed into place, then `active.json` is written atomically. Open screens reload in place and keep their state. When the strings table changes, open screens re-render.
- **Rollback:** a screen that fails to decode falls back to the bundled one. When a downloaded screen is first read, `opening.json` names it for 5 seconds; quitting the app clears the file. If the app dies in that window, the next launch serves that screen from the bundle for the rest of the revision (`crashed.json`, logged as "the app quit while it was opening"). A bad revision as a whole is replaced by publishing a revert (`--revert`), which is a newer revision.

## Next gaps

1. **Contracts and prelude for runtime compiles.** Pass the update's signed `contracts.json`, prelude and families to LoomCompileService for skin, override and user-prelude compiles. Then drop `contracts.json` from `ABI_ROOTS` behind a publisher check that existing contract signatures never change.
2. **Mapped declarations.** Implement the `maps` declarations described above, once the typed bindings land.
3. **Function versioning.** Stamp the set of implemented app-wide functions into the baseline, so that the publisher refuses a new screen that calls an unshipped function before it goes out. The app already refuses it at open.
