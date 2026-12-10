# LoomParityLab

DEBUG code in `packages/AppLabs/Sources/AppLabs/LoomParityLab.swift`. It runs inside the Debug app binary and exits before an account opens. With `InputDataController` and `GeneralRows` gone, the packaged parity scenes left are `chat.bubbles` and `chat.history`; the built-in scenes below still check controls, shaders, motion, media thumbnails, leaks and the compile service. New screens are proved with flow tests and shots ([START_HERE §7](../../START_HERE.md#7-testing)).

```
TG_ISOLATED_PROFILE=1 TG_LOOM_LAB=<dir> [TG_LOOM_LAB_SCENE=<scene>] [TG_LOOM_LAB_DARK=1] [TG_LOOM_LAB_PROFILE_X=bgX,x0,x1] \
  <DerivedData>/Build/Products/Debug/Telegram.app/Contents/MacOS/Telegram
```

| Scene | Purpose |
|---|---|
| `<package>.<screen>` | Packaged `@objc(LoomLabScene_<id>)` scenes discovered at run time (`chat.bubbles`, `chat.history`). |
| `strengthmeter` | Password strength meter rendering check. |
| `controls` | Native and Loom control showcase. |
| `shaders` | The same screen plain (`tgui.png`) and with `.shader("identity")` on the card, the gradient and two texts (`loom.png`). By the user's decision, shaded content is exempt from the 2/255 rule: CARenderer composites antialiased text edges slightly differently. The diff is a regression gauge, about 235 px with max 5; investigate if it grows. Also writes `gallery.png` with every built-in shader. |
| `effects` | Loom only, no legacy counterpart: gradients, styled shadow, blur, 3D rotation, masks and paths; writes `loom.png`. |
| `motion` | Loom motion and animation check. |
| `editor` | Loom debug editor check. |
| `mediathumbs` | Message media thumbnail pipeline check (`LoomMediaImages`). |
| `service` | `LoomCompileService.xpc` cold/warm compile, error, depth limit and crash-recovery check (`service.txt`). |
| `confirm` | Confirmation dialog flow on `settings.logout` (`confirm.txt`). |
| `leaks` | Opens and closes bundled Loom screens 10 times each and checks for retained controllers/views (`leaks.txt`). |
| `tools` | Loom debug agent tools probe (`tools.txt`). |
| `signing` | Bundle signature verifier probe (`signing.txt`). |
| `theme` | Exports the resolved Loom theme (`LoomDebugEditor.exportTheme`). |
| `l10n` | Localization check. |
| `groupCallDisplayAsLoom` | Loom-only group call display-as check. |
| `media-account` (account lab) | Runs `LoomMessageImages.pipeline` (`photo:`, `file:`, `emoji:`) against seeded messages on the offline lab account. |

**Modal shift.** `modal.txt` compares the Loom content band with legacy `TG_LOOM_LAB_MODAL_SHIFT` pt lower (default 10: Loom content starts at 46 pt under the 56 pt header). A Loom modal without a primary button is also 10 pt shorter, and the window centres it 5 pt lower than legacy, so its content sits 5 pt higher: run button-less modals with `TG_LOOM_LAB_MODAL_SHIFT=5` (premiumprivacy, aishortcutlibrary, starAppExamples). Its header then matches legacy 5 pt lower and the band under the content matches legacy 5 pt higher; the "rest unshifted" line counts that move.

**Window state.** Before any window exists, the lab forces every window's key, main and active appearance (`NSWindow.hasKeyAppearance`, `hasMainAppearance`, `_hasActiveAppearance` and their private siblings) to one value, so glass (`NSGlassEffectView`), selection and focus draw the same on both sides in every run, whichever window AppKit made key and whether the app is active. The default is active (the modal Done and close buttons draw their tint); `TG_LOOM_LAB_WINDOW_STATE=inactive` draws every window inactive. component-lab does the same (`--inactive`). The modal header's buttons are clipped to their bounds (no glass shadow), because the shadow reaches about 13 pt into the content band and was counted by the 10 pt shifted comparison (the day-only "336 px max 6"); `TG_LOOM_LAB_HEADER_SHADOW=1` keeps it.

**Offline lab account.** Account scenes (`media-account` and packaged `@objc(LoomLabScene_<id>)` scenes declaring `@objc public var context: AnyObject?`, or scenes dispatched via `TG_LOOM_ACCOUNT_LAB`) run under `TG_LOOM_LAB` on the isolated profile with a lab-only `AccountContext` (`LabOfflineAccount` at the end of `LoomParityLab.swift`); `TG_LOOM_LAB_OFFLINE_ACCOUNT=0` disables the offline lab account.
- Its AccountManager and Postbox live in `<dir>/offline-account`, recreated every run. The lab exits with 4 and `error.txt` when `TG_ISOLATED_PROFILE` is unset or `<dir>` is inside the app group container.
- The network runs on an engine whose sessions hold every request and never send it; the account manager also carries a dead SOCKS proxy (127.0.0.1:9) in case anything falls back to MtProtoKit. Every 100 ms the lab lists the process's sockets (`proc_pidinfo`) and exits with 4 on any TCP or UDP connection to a non-loopback address. `network.txt` records the offline engines, the requests held and the connections seen (none); `offline-account.txt` lists the setup steps (postbox seeded, account opened, ready).
- `media-account` on the offline account first adds three messages to Bob's chat: a photo (90x60 thumbnail and 1200x800 JPEG in the media box), a text with a custom emoji entity (its file is the message's media, so `resolveInlineStickers` finds it in Postbox) and an animated sticker, so the `photo:`, `file:` and `emoji:` lookups of `LoomMessageImages.pipeline` run offline. Other scenes don't see them.
- Seeded peers: the account Lab User (blue avatar), Alice Cooper (orange avatar), Bob Stone (no photo, letters), Lab Group (creator, 125 members, green avatar) and Lab Channel (broadcast, purple avatar), each with one message in the chat list. Avatars are generated JPEGs stored in the media box, so they draw offline and identically on any machine.

**Input context probe.** The probe sends native key events through the same `Window` dispatch as the helper. `panelResult` lists the helper's returns for the event in dispatch order. `reached` lists the fallthrough recorders that ran. Each recorder returns `.rejected`, so the field can also appear in `fieldKeys` on the same step.

| `route` | Evidence and example |
|---|---|
| `panel` | The helper returned `.invoked`. For example, Down in mentions records `panelResult=[invoked]`. |
| `reached` | A caller recorder ran. Escape in hashtags with only a highlight can record `panelResult=[rejected] reached=[MajorNavigationController.Escape]`. |
| `field` | The text view received `keyDown` with no caller recorder reached. For example, plain Left in mentions can record `panelResult=[invokeNext] reached=[] fieldKeys=[123]`. |
| `unobserved` | The trace has no terminal route evidence. For example, `route=unobserved reason=fieldLostFocus` when focus has moved. Other reasons are `panelHidden`, `fieldKeyDownMissing`, and `eventUnavailable`. |

A skipped click is logged as `click skipped (<reason>)`.

**Output in `<dir>`:**
- `tgui.png` and `loom.png`;
- `diff.png`, with differing pixels in red;
- `diff.txt`:
  - band profiles: y and x ranges of content, over the whole image and inside the card or the `PROFILE_X` range;
  - the count of pixels differing by more than 2/255;
- `timing.txt`: build-to-first-commit time, layers and views for both.

**Adding a scene.** Add an `@objc(LoomLabScene_<id_with_underscores>)` class under `#if DEBUG` in the feature package (see `ChatBubbleLoomLab.swift`) that builds the legacy view and the Loom screen side by side. Tune offsets with the band profiles until the count is 0.

**Running it.** Run it while your own Debug app instance is closed or not, it doesn't matter: the lab uses an isolated profile. Never run it while a build is in progress or after a failed one: packages outside SharedCore (InputDataUI and the other modal subclasses) live in `Telegram.debug.dylib`, so a new SharedCore with an old dylib calls the wrong vtable slots (a new `open` member in TGUIKit shifts them) and crashes in odd places, such as `-[ModalBackground colorUsingColorSpaceName:]`. Both labs refuse to start, write `error.txt` and exit with 3 when `PackageFrameworks/SharedCore` is newer than `Telegram.debug.dylib`.
