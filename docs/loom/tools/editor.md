# Loom editor

> The engine parts of this page are mirrored to the engine repo as [docs/tools/editor.md](https://github.com/TelegramMessenger/Loom/blob/main/docs/tools/editor.md). Edit them there first, then copy the change here. The Telegram parts (how the app opens the editor and the Telegram gallery pages) live only here.

`LoomEditorView` and `LoomEditorBrowserView` (`packages/Loom/Sources/LoomTools/Editor/`) form the developer window shared by the app, LoomLab, AssistantStudio and the UI tests.

## Window layout

- **Three-zone layout:** translucent `.sidebar` workspace browser (searchable, collapsible sections for pages, plugins, projects and Demo tools), center code editor with optional minimap, and right live preview stage with device frames, zoom and theme controls.
- **Open tabs bar:** Loom-rendered tab strip at the top of the workspace (`⌘W` closes the active tab and immediately releases its `LoomEditorView`, `LoomView` and `LoomRuntime`).
- **Collapsible bottom panel (`⌘J`):** unified Loom tab bar for **State**, **Events**, **Tree**, **Journal**, **Profile**, **Bytecode**, **Tests**, **Diagnostics**, **Tools** (Demo extras) and a dockable **Assistant** tab.
- **Dockable AI assistant (`⌘K`):** docks either as the right side panel or as a bottom panel tab, with a one-click dock toggle in both headers.
- **Persistence & focus mode:** split ratios, sidebar/panel collapse state, selected bottom tab, minimap visibility, assistant dock mode, preview preset and zoom persist via `LoomEditorLayoutStore` (`UserDefaults`). **Focus mode (`⌘⇧F`)** hides the sidebar, tabs, bottom panel and assistant side panel, restoring them on exit.
- **Unified toolbar & status bar:** Loom-rendered chrome (`EditorChromeDocuments.swift`) with **Run**, **Test**, **Build**, **Export** and **Install / Apply** buttons with live state pills (`idle`, `running`, `passed`, `failed`, `disabled`), plus a 26 pt status bar showing clickable errors/warnings count, compile & render times, node/layer counts, bytecode size, active signature, cursor `Ln, Col`, current file and trust badge.

### Keyboard shortcuts

| Shortcut | Action |
|---|---|
| `⌘P` | Quick Open (pages, plugins, projects) |
| `⌘⇧P` | Command Palette (actions, panels, presets, themes) |
| `⌘B` | Toggle workspace sidebar |
| `⌘J` | Toggle bottom tools panel |
| `⌘R` | Run tests |
| `⌘K` | Toggle or open AI assistant |
| `⌘/` | Toggle line comment |
| `⌘⇧F` | Toggle focus mode |
| `⌘⇧L` | Toggle Library Browser |
| `⌘+` / `⌘-` / `⌘0` | Preview zoom in / out / 100% |
| `⌘W` | Close active tab (releases preview runtime) |
| `⌘S` / `⌃I` / `⌃Space` | Save or apply / format / trigger completion |

## Opening it

- **In the app.** Telegram's screens, the demos and the library now open in [Loom Developer](loom-developer.md#project-kinds); ⌘⌥L opens Loom Developer on the front screen. The editor window below still opens a chat file, and LoomLab uses it; the workspace shows previews with `LoomPreviewPane`, the editor's preview on its own.
- **From a chat (Debug).** A `.loom` document opens in the editor. If the file name matches a bundled screen id, Save installs it as that screen's override.
- **Trust.** A bundled screen, its override, and a chat file named after a bundled screen id compile and preview with app trust and the app's libraries, exactly like the running screen (`LoomEditorConfiguration.bundledScreen`). Any other chat file compiles untrusted (`LoomEditorConfiguration.chatFile`).
- **In LoomLab.** `swift run -c release --package-path tools/loom-lab LoomLab` opens the gallery and the demo list with the editor.
- **Developer screen.** Settings > Developer > Loom has one **Loom Developer** row ([loom-developer.md](loom-developer.md)): its Screens navigator replaced the Loom Editor screen browser and its Demos navigator replaced the Loom Demo window. Debug adds **Reset Loom Overrides**, which deletes every override after a confirmation (the `theme` export stays).
- **Release.** Release has Loom Developer with its screens and demos (`LoomEditorInstall.swift`, `LoomDemoInstall.swift`). There is no override folder, so screens open read-only; the editor writes only its layout preferences, the downloaded sources in the app's Application Support and files you export through a save panel. CI builds strip the `.loom` sources, so the first open downloads the build's baseline from the `loom_macos` channel ([files-and-overrides.md](../screens/files-and-overrides.md#downloaded-updates)) behind a loading sheet (`developer.loomsources`) and lists the screens from it; without an account, a connection or a published baseline the sheet says why and offers **Try Again**. ⌘⌥L, chat-file previews, the assistant and agent tools, the plugin pages, mockups and checkout live reload stay Debug only (`LoomDebugPreview.swift`); without an assistant the toolbar hides its **Assistant** toggle.
- **Trust in Release.** Demo pages run as in Debug: at app trust, except the scoped-actions page at user trust, with the gallery's in-memory `store`, the account's media and images, and the read-only `telegram` library (`account.telegramReadLibraries()`: every read and event source; the write functions are declared but have no backend). Message Finder also gets `finder.avatarColor` and `finder.open`, which opens a chat the hidden-chats visibility allows. **New screen** gets the same libraries at app trust, so the Telegram examples can be pasted into it.
- **Permissions.** Before an editor or demo document runs, the app checks what its compiled `Document.functions` reach (`LoomEditorConsentInstall.swift`, through `LoomEditorView.consent`): Telegram reads by data category, Telegram writes, links and web pages (`navigate.link`, `website.*`, `webpage.*` and any `url`, `link`, `fetch`, `http` or `web` function), opening chats and screens (`navigate.*`, `ui.open`, `ui.push`, `finder.open`), other Telegram app libraries, and the shared demo `store`. A document that uses any of these except `store` shows a placeholder instead of the preview, starts no sources, and runs only after **Review Permissions** opens the `developer.loomconsent` sheet (styled like the plugin install sheet, with its permission strings) and you choose **Allow and Run**. Engine-only documents and the bundled screens' own sources run without asking; edits that stay close to an approved document and add no capability keep running, while a new capability or a pasted different document asks again. Approvals for demo pages are kept by page path, content hash and capability set; anything else is approved for this session only. Settings > Developer > Loom > **Reset Loom Permissions** forgets them all. Nothing else, including the AI assistant and agent tools, can approve.
- **Demo download.** `LoomDemoCatalog` fetches only what the two manifests list from raw.githubusercontent.com, with safe relative paths (letters, digits, `.`, `_`, `-`, `+`), at most 512 files, 2 MB each and 64 MB in all, into `Application Support/Loom Demos`. In the app (`LoomDemoCatalog.parsesInServices`) the 64 KB manifests are parsed by LoomAssetService (`json`) and images are decoded by ImageDecodeXPC; `.loom` sources compile only in LoomCompileService.
- **Headless screenshot.** `LoomLab --editor-shot <demo|file.loom|gallery:<page>|browser:<page>> out.png [find:<text>] [caret:<n>] [type:<text>] [accept] [complete] [movedown:<n>] [moveup:<n>] [hovercode:<symbol>] [sighelp] [library[:<query>]] [libraryfilter:<all|libraries|prelude|stdlib|views|modifiers>] [librarypick:<name>] [libraryinsert] [inspect] [hover:x,y] [pick:x,y] [dark] [width:<i>] [preset:<fit|compact320|sheet380|panel480|wide640|floatingPanel|sidePanel|widgetCompact|widgetLarge>] [zoom:<scale>] [minimap] [focus] [sidebar:<on|off>] [panel:<on|off>] [tab:<id>] [runtests] [quickopen] [palette] [dock:<side|bottom>] [reveal:<id>] [tap:<id>] [tree] [treepick:<id>] [wait:<s>] [size:WxH] [key:<name>] [keydown:<name>] [keyup:<name>] [hold:<name>:<s>] [click:x,y] [drag:x1,y1,x2,y2]` (points in the preview, top left; also `galleryfile:<path>`). The windows never take keyboard focus.

## Code

- **Typography & syntax theme.** SF Mono 12.5 pt (19 pt line height) with Day and Night palettes tuned to Telegram macOS, current-line highlight, accent gutter bar, bounded bracket matching (`() [] {}`), and an optional debounced code minimap with diagnostic ticks and viewport scrubbing.
- **Diagnostics & inline previews.** Wavy error/warning squiggles, clickable gutter dots, inline diagnostic pills, hover cards for diagnostics and docs, inline color swatches next to theme color tokens (`.accent`, `.card`, …) and `#RRGGBB` literals, and inline image/SF Symbol thumbnails next to `Image("…")` / `RowIcon(name: "…")`. Click the status-bar badge or gutter dot to jump to the diagnostic, or apply available quick fixes in the Diagnostics tab.
- **Completion.** It appears while typing and on Esc or ⌃Space. Return or Tab accepts, ↑↓ move. Each row shows a kind badge (`pure`, `action`, `source`, `async`, `component`, `modifier`, `view`, `library`, `timer`, `type`, `field`, `enum`, `state`, `token`, `string`), typed signature with parameter labels, required trust/permission badge (`app`, `user`, `chats.read`, …) and a one-line summary, alongside a live documentation detail pane (full summary, parameters, return shape and example). Backed by a cached per-library-set index (`LoomCompletionIndex`) so queries over thousands of items complete in well under 16 ms. It is context-aware and respects document trust and imports:
  - `import …` suggests libraries permitted by the document's trust (`.untrusted`, `.user`, `.app`);
  - `lib.` offers that imported library's functions. The Telegram registry includes every read source, organized into subgroups such as `telegram.chats.` and `telegram.messages.`. Source arguments with a fixed set of string values offer those values;
  - `await …` and `await(timeout: …) …` in actions suggest async library functions and local async helpers. Signature help and hover identify the overload used at the call site;
  - views, prelude components (from `LoomPrelude`), document components and functions, module exports, stdlib functions (including method syntax), timers (`after`, `every`, `debounce`, `throttle`, `.cancel()`), types and enum cases;
  - the plugin reference includes `plugin`, `network`, and manifest extension points. When comparing `context.point` or `input.point` to a string, completion offers the registered point names. Plugin calls run through the plugin compiler and host;
  - `.modifiers` (view modifiers, `Span` modifiers, and 3D modifiers inside `Scene3D`);
  - theme colour tokens inside `.color(.…)` / `.background(.…)`;
  - font styles in `.font(.…)` and enum values;
  - `$state` bindings and typed record fields (`record.field`);
  - l10n keys inside `l10n("…")`, image names inside `Image("…")` / `RowIcon(name: "…")`, and expressions inside `\(…)` string interpolation.
- **Signature help.** While typing arguments, both the status bar and a floating signature popover highlight the active parameter (positional or labelled) with its type and summary.
- **Hover docs & jump.** Hovering over any identifier in code opens a floating documentation popover showing the full entry (signature, kind, trust/permission, summary, parameters, return shape, example or prelude definition). ⌘-click or ⌥-click jumps to a document-local declaration (`state`, `component`, `func`, `type`, `enum`) or opens the symbol's entry in the Library Browser.
- **Library Browser.** Click **Library** in the top bar (or press ⌘⇧L) to toggle a searchable, filterable sidebar (`All`, `Libs`, `Prelude`, `Stdlib`, `Views`, `Mods`) listing every symbol available at the document's trust level, grouped by library/feature with `imported` badges, full documentation, and an **Insert** button (automatically adding `import <lib>` when needed).
- **Editing keys.** Auto-pairs for `() [] {} ""`; Return between braces opens a block; a typed closer dedents; ⌘/ comments lines, ⌃I formats, ⌘⇧L toggles the Library Browser, ⌘F finds; undo.

## Preview

- **Updates.** It recompiles 120 ms after the last keystroke and keeps state across edits. The status bar shows compile and render time, node count, binary size and layer count.
- **Inspecting.**
  - With Inspect on (or with ⌥ held), hovering outlines the element, displays a floating `kind · W × H` HUD pill, and clicking jumps to its code and selects it in the Tree tab.
  - Moving the caret outlines the element it belongs to (the compiler's source map).
- **Device frames, zoom, and environment.** Presets for **Fit**, fixed widths (`320`, `380`, `480`, `640` pt), **Floating Panel**, **Side Panel**, **Widget Small** and **Widget Large** over a dot-grid stage; zoom from 50% to 200% (`⌘+`/`⌘-`/`⌘0`) with unscaled inspector coordinates; Day/Night/Current theme switcher; RTL, raster scale (`Auto`/`1×`/`2×`/`3×`), locale (`Sys`/`EN`/`DE`/`AR`), overlays (Bounds/Perf/Keys) and Reset state.
- **State.** The State tab edits slots live (checkboxes for booleans, literals for the rest). Events lists every `emit`.

## Captures

Captures generated with `LoomLab --editor-shot`:

- [Diagnostics](screenshots/editor/editor-after-diag-day.png)
- [Command palette](screenshots/editor/editor-after-palette-day.png)
- [Tests](screenshots/editor/editor-after-tests-day.png)

## Demo gallery

The [Demo tools guide](demo.md) covers the developer toolbar, panes and fixtures.

`LoomGallery` (`packages/Loom/Sources/LoomTools/Gallery/`) is a set of documents in sections (`LoomGallery.sections`; the browser sidebar shows a header per section and the filter matches section names too) with live examples of everything the engine does, opened by the **Demo** button in the editor's top bar (shown when the host sets `LoomEditorView.openDemo`), the ⌘⌥L menu, the Developer screen and LoomLab. Each section has a title, a one-line note and a working example; Inspect (or ⌥-click) on an example jumps to its code. Pages:
- **Layout:** stacks, Grid, LazyGrid with grow/shrink reflow, List with sticky headers and swipe actions, horizontal ScrollView, Pager, Wrap, ViewThatFits.
- **Text:** fonts, spans and links, markdown, spoilers, custom emoji, Quote and CodeBlock, selection, the counter, TextField, SearchField, CodeField, RichInputRow.
- **Controls:** Button states, Toggle/Switch/Checkbox/Radio, Slider (plain, the `lineWidth:` knob slider, vertical), StepSlider, Segments, DatePicker, TimePicker, ColorPicker, `ui.menu`, `onMenu`, inline `Menu`, tooltips, keyboard focus.
- **Visuals:** shapes, Path and Svg, gradients (linear, radial, wallpaper, shimmer), shadows, animated blur, glass and glassGroup, backdrop blur and materials, particles, replicate and spoiler dust, shaders and MetalView, Waveform, PieChart and Path/Rect charts.
- **Motion:** transitions (fade, pop, slide, bounce, grow|shrink), spring curves, a 3D flip, keyframes with restart and scrub, matchedGeometry, reveal and content transitions.
- **Media:** symbol and theme images, crossfade, content modes, Svg, Lottie, stickers, custom emoji, hosted video with `aboveNatives`.
- **Loom2D** and **Loom2D + native views:** a physics scene (drag, joints with a motor, collisions, shake, confetti), and bodies resting on a native text field and switch, drawn over or under them.
- **Loom3D** and **Loom3D + native views:** meshes, voxels, lights, shadows, PBR, spin and move, picking; and a `Panel3D` of real controls in the scene with a native field over it. A view hosts one Physics world and one Metal scene, so each combination is its own page.
- **Games** (`GalleryGames.swift`): six small original games with keyboard and mouse controls, a score and a restart; click the game first so it gets the keys. 2D: Shard Breaker (brick breaker, `p2d.body` keeps the comet's speed), Lantern Leap (platformer: `p2d.raycast` ground check, a kinematic mover, sensor lanterns), Comet Sweep (top-down shooter: spawned bodies, `bullet: true`, `p2d.burst` sparks). 3D: Grotto Tilt (tilt maze: `g3d.gravity`, sensor pits, follow camera), Slab Stacker (stacking with real 3D physics, `on collide3d` with the ground ends the round), Canyon Glide (fly-through: `on tick` flight, follow camera, streamed gates, `g3d.hit` spires).
- **Loom2D** capability pages (`GalleryEngine.swift`): joints and motors (a motorised revolute rotor, a rope chain, a revolute bridge, a prismatic lift, a weld), picking and hit tests (`p2d.pointQuery` on click, a `p2d.raycast` laser on drag with the hit point and normal), and a stress page (up to 2400 bodies with an fps readout from `time.frame()`).
- **Loom3D** capability pages: lighting and shadows (sun azimuth and elevation, orbiting point lights, ambient and fog), materials (a PBR roughness × metalness grid, unlit vs lambert vs PBR), joints and motors (hinge motor, slider lift, ball-joint chain, spring, fixed), picking and hit tests (`on tap3d` pins, `g3d.raycast` normals, `g3d.hit` overlaps), camera controls (perspective, ortho and follow cameras built from state) and a stress page (up to 2000 rigid bodies or 10000 instanced spinning nodes, fps readout).
- **Native + 2D** (`GalleryNative.swift`): native sliders, switches, a text field and buttons drive gravity, wind, colour, a motor and the clock live; balls bounce off the frames of a real text field, switch and button, and a slider moves the field while its static body follows.
- **Native + 3D**: a 3D object viewer beside a native settings form (shape, PBR material, orbit and zoom camera, lights, shadows); liquid glass, a backdrop-blurred HUD and native controls over a live scene; native text and tappable emoji on `Panel3D` layers and texture panels.
- **State and logic:** state and bindings, functions and lambdas, list actions, `emit` (see the Events tab), `l10n` and `plural`, theme tokens and light/dark pairs (use Day/Night), accessibility.
- **Telegram** (`TelegramReadLibrary.galleryPages`, [telegram-api.md](../engine/telegram-api.md)): interactive mini-app pages covering the read-only `TelegramEngine` bindings (live chat and unread badge, calendar day picker, date-range stats with native charts, filtered search, inbox, folders, profile and members, shared media gallery, forums, channels/feed, stickers/emoji/GIF search and packs, stories and uploads, gifts and Stars balance, calls history, Saved Messages tags, admin statistics, link resolver, contacts/bots, and themes/localization), backed by the real account in the app and `TelegramReadMockBackend` in LoomLab.

Gallery documents compile at their configured trust with the host's libraries. In the app they get the account's media and image sources, so Lottie, stickers and custom emoji are real; LoomLab draws stubs. `EditorTests.testEveryGalleryPageCompilesAndRendersAtItsConfiguredTrust` compiles and renders every page.

## Tree

The **Tree** tab (next to State and Events) shows the element tree of the preview: kind and `#id`, the frame in the preview, the number of Core Animation layers in the element's subtree, and flags (`hidden`, `culled` for an element that has no rendered layer now, `lazy n` for a lazy list). Selecting a node outlines it in purple in the preview and moves the caret to its code (the nearest element with source); picking an element in the preview (Inspect or ⌥-click) selects its node. It refreshes after each compile and, while the tab is shown, a quarter second after preview updates.

## Saving

- **⌘S** writes `<overrides>/<id>.loom`, and the running screen reloads in place.
- **Live** applies every successful compile.
- **The contract.** A screen that drops a state slot of the bundled screen is shown with a warning and is not applied. Revert loads the bundled source.

## Programmatic use

These calls drive the editor the same way the tests and the shot tool do, and agents can use them:
- `type`, `select`, `acceptCompletion`, `triggerCompletion`, `moveCompletion`, `showSignatureHelp`, `hoverCode(at:)`, `hoverCode(symbol:)`, `hideCodeHover`, `jumpToDefinition(at:)`, `jumpToDefinition(symbol:)`, `setLibraryBrowserVisible`, `searchLibraryBrowser`, `filterLibraryBrowser`, `selectLibraryBrowserItem`, `insertSelectedLibraryBrowserItem`, `pick(previewPoint:)`, `hover(previewPoint:)`, `setInspecting`, `selectTheme`, `selectWidth`, `showTree`, `selectInTree`;
- read back `source`, `title`, `selectedCode`, `completionLabels`, `completionItems`, `completionSelectedDoc`, `signatureHelp`, `isSignaturePopoverVisible`, `hoveredDoc`, `isLibraryBrowserVisible`, `libraryBrowserItems`, `libraryBrowserSelectedDoc`, `errorText`, `outlinedNodes`, `treeRows`, `treeSelection`.
- `LoomEditorBrowserView` / `LoomEditorBrowserWindow` put a sidebar of `LoomEditorBrowserItem`s (title, subtitle, a configuration factory) beside the editor; the app uses it for the screen list and the gallery, LoomLab for its main window.
