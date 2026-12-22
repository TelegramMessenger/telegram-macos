# Loom plugins

Open **Settings → General → Plugins → Add Plugin**. Search the official repository or paste one of its links. Every plugin dialog (Add Plugin, the install review, permission and write confirmations, Details) is a standard Telegram modal that grows out of the button or row that opened it, and install or verification errors appear as a toast. **Open** on a plugin's card opens its page, chat list entry, tab, floating panel or window; the card's ••• button (or a right click) holds Details, Edit in Loom Developer, Restore, the edited-copy update actions and Uninstall. The install review shows the verified signer, the publisher’s reason for each permission and Telegram’s explanation of what it allows. Required switches start on and must stay on to install. Optional switches start off. The risk assessment follows your selection. High and critical risk is shown in red. A signed plugin (the official repository key, or a file signed with the exact certificate that signs this app) is only warned about; an unsigned assistant draft also requires typing the confirmation phrase. Telegram rejects undeclared permission use and marks permissions for which the review found no use.

Use the installed plugin’s details to change grants or read its access journal. Revoking a required permission disables the plugin. To resume it, restore the required permission and turn the plugin back on. A newer release goes through review again. Uninstalling removes the plugin’s store, journal, cached package and saved panel positions.

Start with the [template](../../../tools/loom-plugins/template) and give it a unique ID. Add Loom files under `documents/`, optionally add PNG or JPEG images, 3D models or sounds under `assets/` and string tables under `l10n/`, then declare the extensions you want to expose in `plugin.json`.

```sh
swift run --package-path packages/LoomPlugins loom-plugin check tools/loom-plugins/template
swift run --package-path packages/LoomPlugins loom-plugin run tools/loom-plugins/inbox-zero panel
swift run --package-path packages/LoomPlugins loom-plugin shot tools/loom-plugins/chat-insights panel night /tmp/chat-insights.png
swift run --package-path packages/LoomPlugins loom-plugin pack tools/loom-plugins/template /tmp/hello.loomplugin
```

The runner uses an in-memory store and `TelegramReadMockBackend` (`--mode populated|empty|loading|error`, `--locale en|ru`, `--deny <grant>`, `--deny-all`, `--tap <id>`). `shot <package> <entry> <day|night> <png>` captures a document with that fixture. Use `panel-shot`, `settings-shot`, and `consent-shot` to capture the native panel, Settings and the install review. `drag-bench` sends window position updates at 120 Hz and counts additional layouts of its parent view. The **Plugins** section of the Loom **Demo** gallery also contains the sample plugins. Use [the signing instructions](manifest.md#signing-a-local-developer-package) to install a developer package in Telegram.

## Views and native components

`LoomSandboxViews` in `packages/LoomCompilerXPC` is the one list of views an add-on or a message widget may use. `LoomPluginRuntime.validate`, `LoomWidgetProfile.validate` (in the compiler service and again in the app) and Dictator's guide all read it: `allowedViews(.plugin | .pluginBackground | .widget)` lists the views, `surfaceGuide` describes glass and materials, and `blocked` names every blocked view or modifier with its reason. A document that uses a blocked view is refused with that reason, for example `Media is one of the unsupported views in add-ons: …`.

Add-ons and widgets get the app's native components. `Toggle` and `StepSlider` are the engine's drawn Telegram switch and step slider, `.glass(…)` and `.glassGroup(spacing:)` use the app's liquid glass, and `.backdrop(material:)` takes `window`, `light`, `dark`, `ultraDark`, `hudWindow`, `titlebar` or `menu`. The app installs the glass through `LoomSandboxNatives` at launch. Control state stays in the document: the controls only report the new value. At most 16 views per document may carry glass or a material, and none inside a `for` loop or list. Without the app (tests, `loom-plugin`), the engine paints its own versions.

Still blocked: `Media` (plays account media through the app), `CodeField` (imitates sign-in code entry), `Svg` and vectors, `.shader`, `.rasterize`, `.replicate`, `.onDrop`, markdown and rich text, `.mask(content)`, raw `.backdrop(blur:)` filters, `Tilemap` outside message widgets, `Sprite` outside message widgets and continuous `Physics`, `Physics` in background entries and screen overlays, and `Particles` in background entries. TextField keeps the engine's field instead of the app's rich input, which loads custom emoji from the account.

## Physics and particles in add-ons

Pages, panels, tabs and other foreground entries may use `Physics { … }` (with `.body`, `.joint`, `.letters` and `import p2d`) and `Particles(…)` as one-shot effects. Pages, tabs and emptyChat panes may also run a game world, `Physics(continuous: true)` (engine 1.5.0, see [continuous game worlds](#continuous-game-worlds)). The host sets `LoomEffectBudget.plugin` on every foreground plugin view and `LoomEffectBudget.pluginGame` on pages, tabs and emptyChat panes (`LoomPluginSession.makeView`, `LoomPluginPoint.hostsGames`), and the engine enforces it whatever the document does:

| Limit | Value | Enforced in |
|---|---|---|
| Run length | 2 s of visible time, 240 solver steps or 240 ms of frame time, whichever comes first; then the world freezes where it is | `LoomPhysicsPlugin.accountRun` (Loom2D) |
| Starting a run | the first run of a view is free; every later run needs a click, key, command or drag handled by that view after the previous run started; one during a run replaces it with a fresh 2 s | `LoomUserActionGate`, `LoomRuntime.userActions` |
| Size | 300 bodies, 100 joints, 300 `p2d.burst` pieces | `applyConfig`, `jointLimit`, `emit` |
| Frame rate and steps | 60 fps, 120 Hz solver, 4 substeps, 4 steps per frame, `timeScale` ≤ 1 | `applyConfig`, `applyGameConfig`, `LoomView.loomFrames` |
| CPU | 8 frames in a row over 4 ms end the run | `accountRun` |
| Visibility | the clock stops while the view is hidden, minimised or occluded | `LoomFrameClock` |
| Containers | up to 4 `Physics` containers per view, each its own world; all of them share the 300 body and 300 piece caps | `LoomPhysicsPlugin.assignContainers`, `admitsBody`, `emit` |
| Particles | every emitter fires once: at most 0.5 s of emission, lifetime + lifetimeRange ≤ 2 s, 300 particles per burst, 4 bursts per user action (the first 4 are free) | `Renderer.applyEmitter` (LoomUI) |

So a document can't keep a simulation or an emitter going on its own: a timer, a source or a re-shown container gets no new run, and the drain per user action is bounded (about 2 s × 30 frames × 4 ms).

`LoomSandboxEffects.violation` (called from `LoomSandboxViews.violation(_, profile: .plugin)`) refuses at install the forms that only make sense continuously, with a clear message: `on tick` and `on fixedTick` handlers next to `Physics` when no container is `continuous: true`, `Physics(camera:, world:, timeScale:, tickHz:)` on a container that isn't continuous, `maxBodies` over 300 (320 in a continuous container), `hz` over 120 (60 in a continuous container), more than 4 substeps, more than 4 `Physics` containers or one inside a `for` loop, and `Particles` whose options aren't literal, whose lifetime + lifetimeRange is over 2 s, whose `duration` is over 0.5 s, whose burst (birthRate × duration summed over cells) is over 300, more than 4 emitters, emitters in loops and images other than the SF Symbol list. Dictator's guide reads `LoomSandboxViews.effectsGuide`.

Screen overlays keep their own continuous `Particles` profile (snow, sparkles) and no physics; message widgets keep continuous physics under the untrusted limits.

### Continuous game worlds

A game (Terminal's farm) needs characters that walk and react all the time. `Physics(continuous: true) { … }` in a page, tab or emptyChat pane runs without the one-shot run cap, under `LoomContinuousBudget.plugin`:

| Limit | Value | Enforced in |
|---|---|---|
| Where | only views with `LoomEffectBudget.pluginGame` (`LoomPluginPoint.hostsGames`: page, chatListMenu, tab, emptyChat); elsewhere the container runs one-shot runs | `LoomPluginSession.makeView`, `LoomPhysicsPlugin.applyConfig` |
| Visibility and focus | runs only while the view is on screen (not hidden, minimised or occluded) and Telegram is active with the view's window key; resumes when focus returns | `LoomFrameClock`, `LoomPhysicsPlugin.admitContinuous`, `observeFocus` |
| Idle | pauses after 60 s without a click, key, command or drag handled by the view; the next one resumes it | `accountContinuous` |
| CPU | pauses after 3 seconds in a row over 40 ms of main-thread time per second (solver, handlers and `on tick`; 16 × in Debug builds); the next user action resumes it | `accountContinuous` |
| Size | 64 dynamic or kinematic bodies and 256 static ones over all containers; 300 confetti pieces | `admitsBody`, `emit` |
| Rate | 60 fps, 60 Hz solver, at most 4 substeps and 2 steps per frame, `timeScale` ≤ 1, `on tick` ≤ 30 Hz | `applyConfig`, `applyGameConfig`, `runTick` |

Motion that the engine runs costs the document nothing per frame: `p2d.steer` and `p2d.glide` walk bodies, sprite clips play on the physics clock, and `.keyframes(…, restart: n)` hops and pulses run in Core Animation. A document that still integrates something per frame keeps that state in its own slot, driven by `time.frame()` and read only by the view that moves: an update re-evaluates only the subtrees that read a changed slot, so one record holding the whole game (`FarmScreen(f: farm)`) re-evaluates the whole screen every frame while `state hop = 0 from time.frame(30, 0, hopping)` read by one `Text` re-evaluates that `Text`. Per-component frame state (a slot owned by a component instance) isn't available yet.

`Sprite("name")` frame strips work inside a document that has a continuous container (engine 1.5.0). The sheet must come from a `pixels` declaration in the document (text the checker and the engine can bound), never an image file: at most 65536 pixels and 64 frames per sheet, 262144 pixels of sheets and 64 sprites per view (`LoomSandboxEffects.gameViolation` at install, `LoomPhysicsPlugin.admitsSprite` at run time). A sprite is one layer whose `contentsRect` moves over a shared atlas, animated on the physics clock, so it costs no document work per frame. `Tilemap` stays a widget-only view.

The worst case per page is about 40 ms of main-thread time per second for at most 60 s after the last input, and nothing at all while the page is hidden, the window isn't key or Telegram is in the background. Characters walk with `p2d.steer(id, x, y, speed)`, which the engine integrates every step (no per-frame document work), and `on arrive(id)` tells the document when one gets there.

```loom
import p2d
state context = [:]
state plot = [0, 0]
on walkTo(x, y) {
    plot = [x, y]
    p2d.steer("farmer", x, y, 70)
}
on arrive(id) {
    if id == "farmer" { p2d.burst(plot[0], plot[1], 40, 500, ["#f5c542", "#7bc96f"], "farm") }
}
Physics(continuous: true, gravity: [0, 0]) {
    Text("@").font(size: 14).monospaced().frame(width: 12, height: 14).offset(x: 40, y: 80).body(.dynamic, fixedRotation: true, linearDamping: 2).id("farmer")
}.frame(width: 360, height: 240).id("farm")
```

### Haptic feedback

`import haptic` gives add-ons Force Touch trackpad taps (engine 1.6.0, no grant): `haptic.tap(kind)` with `"generic"` (the default), `"alignment"` or `"levelChange"`, optionally `haptic.tap(kind, "drawCompleted")` to land with the next frame, and `haptic.pattern(["generic", 60, "levelChange"])`, where strings are taps and numbers are pauses in milliseconds. A tap is felt only while a finger rests on a Force Touch trackpad; it does nothing on a mouse, so it never carries information on its own. The session sets `view.hapticBudget = .plugin` on every plugin view, whatever the package's trust (`LoomPluginSession.makeView`), and the engine enforces it:

| Limit | Value | Enforced in |
|---|---|---|
| User action | only within 2 s of a click, key or command the view handled (`LoomRuntime.userActionUptime`), so a level-up computed from an awaited `bot.call` reply or an `on arrive` right after the click still plays; a timer, a source or a background entry gets nothing | `LoomHapticGate.admitCall` (LoomUI) |
| Calls | 4 `haptic.tap` or `haptic.pattern` calls per user action | `admitCall` |
| Rate | 8 taps in any second, pattern steps included; taps over it are dropped | `LoomHapticGate.admitTap` |
| Patterns | at most 8 taps within 1 s, taps at least 20 ms apart; a new pattern replaces the one playing | `LoomHapticGate.steps`, `LoomView.playHapticPattern` |
| Visibility | nothing plays while the view is hidden, occluded or minimised or Telegram isn't the active app, checked again before every pattern step | `LoomHaptics.isPresented` |

Message widgets can't import `haptic` (`LoomWidgetProfile.libraries`); a screen overlay or a background entry may call it, but without a user action the view handled nothing plays. `loom-plugin check` asks for `"minimumEngineVersion": "1.6.0"` when a document calls `haptic.`. Terminal's farm, for example, taps `generic` on a harvest, `alignment` on a purchase, a short pattern on a level-up and `levelChange` when the dog catches the player stealing (`bitten`):

```loom
import haptic
on farmFeel(events) {
    for e in events {
        if e.kind == "levelUp" { haptic.pattern(["levelChange", 90, "generic", 90, "levelChange"]) }
        else if e.kind == "harvested" { haptic.tap("generic") }
        else if e.kind == "bought" { haptic.tap("alignment") }
        else if e.kind == "bitten" || e.kind == "caught" { haptic.tap("levelChange", "drawCompleted") }
    }
}
```

Call it from the action that applies the reply (`farmApply` after `await bot.call(…)`); `haptic` calls are actions, so they can't go in a `func`.

### Sharing a picture of the plugin

With the `share` grant (engine 1.8.0), `await plugin.snapshot(viewId?, scale?)` renders the plugin's own view, or one element of it, with its `Scene3D` into a picture Telegram keeps and returns an opaque handle, and `await plugin.share(["image": handle, "text": …, "url": "https://…"])` opens Telegram's share sheet with the picture and the caption filled in after a click or key press; `"peer": peerId` also selects that chat when the plugin may read chats. The user picks the chats and sends it; the plugin learns only `true` (sent) or `false`. Limits and an example are in [Sharing](permissions.md#sharing).

### Selling things for Stars

With the `payments` grant and a manifest `bot` (engine 1.9.0), a plugin sells items for Telegram Stars: its bot creates an invoice with the Bot API's `createInvoiceLink` in `XTR` and returns the link through `bot.call`, and `await plugin.pay(link)` opens Telegram's own Stars payment sheet after a click or key press. Telegram opens it only for invoices of the plugin's own bot; the user pays or cancels there, and the plugin learns only `"paid"`, `"cancelled"` or `"failed"`. The bot grants the goods on its `successful_payment` update, which is the only proof of payment. The full flow, the checks and an example bot are in [Payments (Stars)](permissions.md#payments-stars).

### Real-time multiplayer

With a `socket:<host>` grant (engine 1.9.0), `state room = [:] from socket.connect("room", "wss://chat.example.com/rooms/lobby", "json")` keeps a WebSocket to the plugin's own server open while the view is open: the slot holds the connection `state` and the newest `messages`, `on change(name)` runs for every message, `socket.send("room", value)` sends text or JSON and `socket.close("room")` ends it. Telegram reconnects with backoff, parses JSON in its sandboxed asset service and closes sockets with their view and while it is hidden. A plugin without a server can instead long-poll its bot: endpoints listed in the manifest bot's `longPoll` get 30 seconds instead of 15. Limits, security, a chat and a presence example and the trade-offs are in [Real-time plugins](realtime.md).

### ASCII 3D scenes

`Scene3D(…) { … }.ascii(…)` (engine 1.7.0) redraws a 3D scene every frame as SF Mono glyphs on the GPU: the cell's lightness picks a glyph from `ramp`, depth, normal and difference-of-Gaussians edges pick `| / - \`, and nodes take `.ascii(.water | .grass | .glow | .plain)` for shimmering water, wind-blown grass, glowing lanterns and windows, or raw 3D pixels. The options, defaults and costs are in the engine's `glyphs3d` topic (`loom docs glyphs3d`, section "ASCII rendering"); the gallery page **ASCII farm** (`ascii-farm`) is a complete diorama with a day-to-night cycle, drag to orbit and scroll to zoom. Plugin scenes keep the Scene3D budgets: 24 MB of drawables and offscreen textures for untrusted documents (the renderer lowers its resolution to stay inside), 500 nodes, 100k triangles and a 4 ms CPU frame budget. The scene draws only while it's visible, and keeps a clock only while it has `.water` or `.grass` nodes or `stars:`. `Panel3D(.layers)` views stay sharp over the glyphs. `loom-plugin check` asks for `"minimumEngineVersion": "1.7.0"` when a document uses `.ascii` on a scene or a 3D node.

Engine 1.8.0 makes ASCII scenes readable and characters lifelike. On the scene, `.ascii(quiet:, outline:, focus:, groundDim:, aerial:, aerialRange:)` calms flat `.grass` ground, outlines silhouettes, dims the ground and fades distance; on nodes, `.ascii(.hero)` lifts characters and buildings and `.ascii(.standard, exposure: 0.85)` tames a bright node in the glyphs only, `fill: 0.6` paints a node's cells in its own colour, `edges: false` keeps only its silhouette and `detail: 2…4` with `tint:` draws a small character as a dense cloud of small bright glyphs; `.ascii(crisp: true)` on the scene draws every cell as a flat tile with hard edges, and `levels: N` snaps its colours. On a `Model`, `.footIK(["foot_L", "foot_R"])` plants feet on the ground under them, `.lookAt(target:)` turns head and spine within limits, `.springBones([…])` swings scarves, hair and tails, `.locomotion(walk:, run:, idle:, speeds:)` matches the walk cycle to the node's real speed, and `.mix("blink", additive: true)` layers a clip on top of any other; feet send `footstep` to `on animationEvent`. `Model("crops.glb").part("crop.tomato.ripe")` draws only that node of a model (and pick and hit see only it), so one file can hold many entries without every instance drawing all of them; `g3d.time()` is the scene clock in seconds, rounded to 0.1 ms, which stops while the scene is paused or hidden. `on hover3d(id, x, y, z)` runs only when the node under the pointer changes, and clicks on views above a scene reach them before `on tap3d`. `.material(.glyphs(color, alphabet:))` draws glyphs on surfaces in world space, `.material(.water(color, ripples:))` is dark water with light reflections and rings, `GlyphGrass(area:, …)` scatters glyph cards and `Scene3D(vignette:)` darkens the corners, all with no `.ascii` screen grid; `Scene3D(tiltShift: [focus, band, blur])` blurs the top and bottom of the view like a miniature photo (`loom docs glyphs3d`); `Scene3D(shadowStrength:, shadowAmbient:)` makes shade darker, skinned characters get contact shadows (`contactShadows: false` turns them off) and `.footIK(dust:)` kicks up glyph puffs; `.sway(wind:, push:, kick:)` makes plants lean in the wind, bend around characters and shake on events, `.glyphs(alphabets:)` picks glyphs per glTF material and `inkFloor:` keeps strokes legible at night. `Model(…).meshes(hide:, show:)` swaps outfits by glTF mesh node name. `Particles3D` is a GPU glyph particle system; `import weather from "loom:weather"` builds rain, hail, snow, debris, meteors, fireflies, leaves, petals and dust from it in Loom, and `Scene3D(wetness:, mist:, frost:, gust:, cloudShadows:)` shade the world for the weather. `NavGrid("farm", origin:, size:, cell:, blocked: layout, open:)` is an invisible walking grid over a layout the player changes, and `g3d.path("farm", from, to, radius)` returns smoothed `[x, z]` waypoints around it (`g3d.reachable` and `g3d.nearestFree` suit a build mode's placement preview; `loom docs game NavGrid`). The options are in the engine's `scene3d` topic. `loom-plugin check` asks for `"minimumEngineVersion": "1.8.0"` when a document uses any of them. A page may show up to 4 `Scene3D` views at once (a small scene for an item or a workbench next to the world), each with its own camera and nodes; clicks and hovers go to the scene on top, and only the first one runs `on tick`, `on key` and `Panel3D`s (`loom docs scene3d`). Older engines draw only the first, so a document with more than one `Scene3D`, or one inside `for`, needs 1.8.0. Engine 1.8.0 also doubles the package limits: 128 KiB per source file, 16 MiB per package, 2,048 nodes, 8,192 expressions, 1,024 actions, 64 sources, 512 state slots and 2 MiB compiled per document, 32 models with up to 64 clips each and 64 sounds in 12 MiB; a package over the old limits must declare it ([engine versions](manifest.md#engine-versions)).

```loom
state night = 0.0
Scene3D(camera: .perspective(fov: 40, position: [8, 7, 10], target: [0, 0.5, 0]), background: "#2a2440") {
    Light(.ambient, color: "#9a88d0", intensity: 0.4)
    Light(.directional, color: "#ffbe70", intensity: 1.4, direction: [-0.8, -0.5, -0.3])
    Mesh(.plane).size([30, 1, 30]).color("#4f8a6a").ascii(.grass)
    Mesh(.box).size([0.4, 0.4, 0.4]).position([2, 1.2, 0]).material(.unlit("#ffc46b")).ascii(.glow)
    Light(.point, color: "#ff9d52", intensity: 2, range: 5).position([2, 1.2, 0])
}.ascii(cell: [6, 10], hueShift: 0.4, horizon: "#f0bc9c", stars: night * 0.06).frame(height: 320)
```

## Telegram components

Add-ons and message widgets compile with a subset of the Telegram prelude, so `Screen`, `SectionGap`, `Header`, `Footer`, `Card`, `Row` with `RowIcon`/`RowTitle`/`RowValue`/`RowNext`/`RowCheck`/`RowSwitch`, `SwitchRow`, `LinkRow`, `ActionRow`, `SelectorRow`, `InputRow`, `SegmentRow`, `PeerRow`, `TextButton`, `ImageButton`, `GlassButton`, `ModalWideButton`, `LoadingState`, `EmptyState` and a few more work without imports. `LoomAddonPrelude` in `packages/LoomTelegram` lists them. The compiler service takes their source from the bundled `prelude.loom`, never from the package, and adds it to every add-on and widget compile, with markdown links, `Media` lines and app strings removed. The validators then check the expanded document, so a component can't bring in a blocked view. A component the add-on declares under the same name replaces the built-in one.

- Taps: rows emit `open(id)`, `toggle(id)`, `select(id[, value])`, `input(id, text)` and so on, and the add-on's handler of the same name runs (`on open(id) { … }`). An event without a handler does nothing.
- Icons: `LoomPluginRuntime.sandboxedTheme` lets add-ons draw only the theme icons in `LoomAddonPrelude.icons` (`next`, `check`, `icon.emptySearch`, the settings icons, …). Every other name falls back to SF Symbols. Message widgets draw SF Symbols only.
- Dictator reads the rules, tables and snippets in `addon_capabilities` topic `design` (`LoomDesignGuide.addons`, derived from `design.md`). `AddonPreludeTests` compiles and validates every snippet as an add-on.

## Production sample plugins

All 10 samples ship as `.loom` source only (no `.loomb`), run at `.user` trust with consent-gated permissions, include `en` + `ru` localization and bundled icon assets, and have Day/Night screenshots under [`screenshots/`](screenshots/).

| # | Sample | Extension points | Capabilities exercised |
| --- | --- | --- | --- |
| 1 | [Inbox Zero](../../../tools/loom-plugins/inbox-zero) | `floatingPanel`, `chatHeader`, `settings`, `link` | `messages.unseenReplies` + mentions, narrow `messages.markRead` confirmed writes, `plugin.openChat`, host `peer:` avatars, `on readError` |
| 2 | [Chat Insights](../../../tools/loom-plugins/chat-insights) | `sidePanel`, `chatHeader`, `chatMenu` | Native `Chart` (stacked bars & local-timezone `time.dateParts` hourly histogram), `PieChart`, host `peer:` avatars, module `export type`/`enum` |
| 3 | [Smart Search](../../../tools/loom-plugins/smart-search) | `sidePanel`, `chatMenu`, `command` (`/smartfind`) | Debounced `SearchField`, scoped `telegram.search.count`, async one-shot fan-out count refresh, `plugin.openChat`, record spread |
| 4 | [Translate & Summarize](../../../tools/loom-plugins/translate-summarize) | `messageMenu`, `sidePanel`, `settings` | On-demand `await telegram.messages.translate` / `summarize` (6/min AI limit), `openPanel` payload handoff, `plugin.copyText`, `Enum.allCases` |
| 5 | [Quick Replies](../../../tools/loom-plugins/quick-replies) | `sidePanel`, `chatInputAccessory`, `chatHeader`, `command` (`/qr`) | Composer `chatInputAccessory` strip (`<= 64` elements), narrow `drafts.write` confirmed draft save, `regexFindAll` variable extraction |
| 6 | [Focus Mode](../../../tools/loom-plugins/focus-mode) | `floatingPanel`, `chatMenu`, `settings`, `timer`, `newMessage` | Local `time.dateParts` schedule, `chats.mute.scheduled` host policy sheet (`authorizeMuteSchedule`), confirmed per-chat mute and unmute, micro-batched `newMessage` |
| 7 | [Reminders](../../../tools/loom-plugins/reminders) | `messageMenu`, `floatingPanel`, `widget` (`compact`), `timer` | Host `plugin.scheduleNotification` / `cancelNotification`, compact widget with `openPanel` payload deep link, `plugin.openChat`, record spread |
| 8 | [Link Collector](../../../tools/loom-plugins/link-collector) | `floatingPanel`, `sidePanel`, `chatMenu`, `newMessage` | Structured `msg.entities` + `msg.webPage` + `regexExtract`, micro-batched `input.messageIds` async capture, confirmed `plugin.openURL`, `plugin.openChat` |
| 9 | [Gift & Stars Tracker](../../../tools/loom-plugins/gift-stars-tracker) | `floatingPanel`, `widget` (`medium`), `timer` | Live `stars.balance`, `stars.transactions` ledger tab, gift pricing/supply (`stars`, `convertStars`, `soldOut`), `parseInt`, medium widget deep links |
| 10 | [Read-Later](../../../tools/loom-plugins/read-later) | `messageMenu`, `sidePanel`, `chatListBadge`, `command`, `link` | Tagged reading queue synced via `store`, dynamic `plugin.setBadge`, `plugin.openChat`, record spread & module type exports |

## Minimal examples

| Sample | What to try |
| --- | --- |
| [Phrasebook](../../../tools/loom-plugins/translator) | Open a message context menu and select **Translate with Phrasebook**. It translates a few built-in French phrases locally. |
| [Chat Stats](../../../tools/loom-plugins/chat-stats) | Open a chat and choose **Stats**. The panel charts incoming and outgoing messages. Try pinning it or dragging it onto the chat's trailing edge. |
| [Quick Notes](../../../tools/loom-plugins/quick-notes) | Open **Quick Notes** from a chat menu, type a note and save it. Dock and undock the same document. The note survives reopening. Click **Open as Page** to push the note into the main navigation, or **Preview** to show it in a plugin window. Both carry the orange **Plugin · Quick Notes** badge. |
| [Terminal](terminal.md) | Choose **Terminal** in the Chats header compose (pencil) menu, type `/chats`, then `/open` and a name (Tab completes), then just type to chat. One input line, Telegram's composer: `/` lines are commands for the terminal, everything else goes to the chat; ↑ and ↓ walk the command history. |

The AI Assistant can build and preview plugin drafts. Installing a draft requires a signature accepted by the same installer. See [building UI from plain words](../../../tools/agent-harness/docs/building-ui.md).

[Manifest reference](manifest.md) · [Extension points](extension-points.md) · [Permissions](permissions.md) · [Real-time](realtime.md) · [The composer](permissions.md#the-composer) · [Terminal](terminal.md) · [Runtime isolation](isolation.md) · [Cloud store design (P-13)](cloud-store-design.md) · [Platform gaps & proposals](gaps.md)
