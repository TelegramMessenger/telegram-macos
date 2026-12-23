# Native UI census

Everything the app shows is moving to Loom documents. The end goal is feature code with no macOS dependency, so the UI can run on other platforms. `tools/lint-native-ui` measures what is left: native UI written in Swift, and AppKit used in feature code. The allowlist describes the thin platform layer that stays native. Whatever the lint still counts is the work.

```
python3 -B tools/lint-native-ui                      # totals per pattern
python3 -B tools/lint-native-ui --packages           # packages ranked by native UI left
python3 -B tools/lint-native-ui --all --pattern view-subclass   # every use of one pattern
python3 -B tools/lint-native-ui --allowed            # what the allowlist keeps native, with reasons
python3 -B tools/lint-native-ui --update-baseline    # lower the ceiling after a move
python3 -B tools/lint-native-ui --accept-growth      # record growth the owner approved
python3 -B -m unittest discover -s tools/tests -p 'test_lint_native_ui*.py'
```

The lint takes about a second. CI runs it with `--ci` in the `package-deps` job, and `tools/tgprecommit` runs it for every Swift change. Both fail when a file's count of a native UI pattern grows, and only warn when a platform pattern grows (see [Baseline](#baseline)).

## What it counts

It scans `packages/`, `Telegram-Mac/` and `TelegramShare/`. It skips the Loom engine (`packages/Loom`), `LoomNative`, `LoomAppKit`, labs (`AppLabs`, `PerfLab`, `Sources/*Lab/`) and tests. Superclass chains are resolved across the whole tree, so `final class Badge: Control` counts as a view because LoomNative's `Control` is an `NSView`.

| Pattern | Counts | Moves to |
|---|---|---|
| `view-subclass` | classes that derive from `NSView`, `CALayer` or another AppKit, AVKit, WebKit, Metal or SceneKit view or layer | a document or a prelude component. A part that has to stay native becomes a slot the document places, such as `Media(source)` or an input row |
| `legacy-controller` | classes that derive from LoomNative `ViewController` (including `TableViewController`, `ModalViewController` and `SectionViewController`), `NSViewController` or `NSWindowController`, except `LoomScreenController` and `LoomModalController` subclasses | a Loom screen: a `.loom` document, a library, and a host that only calls `LoomScreens.make` or registers the id ([START_HERE §5](../START_HERE.md#5-creating-a-new-screen)) |
| `generateImage` | `generateImage(` calls that draw on the CPU | `Svg("<svg …>")`, `Path(…)`, `Rect()` in the document, or a theme icon (`icon.<name>`) tinted with `.color(…)` |
| `draw-override` | `override func draw(` | shapes, `Text` and `Svg` in the document |
| `ca-animation` | `CABasicAnimation(`, `CAKeyframeAnimation(`, `CASpringAnimation(`, `CAAnimationGroup(`, `CATransition(` | `.animation(…)`, `withAnimation`, `.transition("…")`, `.keyframes(…)`, `.contentTransition("textMorph")` ([design.md §Motion](../../packages/LoomTelegram/Sources/LoomTelegram/Resources/design.md)) |
| `layer-animation` | `layer.add(_, forKey:)` and the CALayer helpers `animateAlpha`, `animatePosition`, `animateScaleSpring`, `animate(from:…)` and the rest | the same motion modifiers |
| `menu-alert-popover` | `NSMenu(`, `NSAlert(`, `NSPopover(` | `ui.menu`, `await ui.confirm`/`ui.ask`, `ui.tooltip` ([guidelines §9](design/guidelines.md)) |
| `appkit-import` | `import AppKit`, `import Cocoa`, `import LoomNative` (one per import line) | `import Foundation` once the file uses no AppKit type. A file that gets AppKit through `SharedCore` still depends on it, so the types have to go, not just the import |
| `appkit-value` | `NSColor`, `NSFont`, `NSImage`, `NSAttributedString`, `NSMutableAttributedString` in a Loom library (a file whose name contains `Library` or `Libraries`) | platform-neutral values: palette token names, `#RRGGBB` hex, image source and resource ids, raw strings with entity ranges. The document builds colours, fonts and `Text(spans:)` |
| `cg-drawing` | `CGContext`, `NSGraphicsContext`, `NSBezierPath` | document shapes. Pixel processing such as blur, thumbnails or decoding goes to an XPC service ([START_HERE §10](../START_HERE.md#10-untrusted-data-and-xpc-services)) |

The patterns overlap: a `generateImage` closure that draws with a `CGContext` named in its signature counts in both. The first seven patterns are the **native UI** group, and the last three are the **platform dependency** group. The output prints a subtotal for each group.

The lint also says how many `generateImage` calls only tint or compose existing images. Their closures only clip to a mask, fill, and draw images. They are the cheapest to move: each becomes a theme icon key or `Media(source).color(…)`.

Library values, in practice:
- A colour the document only compares or reads as numbers comes from `theme.components([.accent, .red])` in the document, not from a library record.
- A native slot (sticker, Lottie, scene or activity layer) takes the `CGColor` the Loom theme resolves: `InlineStickerItemLayer(…, tint:)`, `LottieColor(keyPath:cgColor:)`. The slot's package converts it to AppKit.
- `NSColor(white:)` is Generic Gray Gamma 2.2, but `CGColor(gray:)` is Generic Gray, so a pale grey shifts by 3 levels. Use `CGColorSpace.genericGrayGamma2_2`.
- A choice between a theme token and a custom palette's hex belongs in the document: hand it the token, the hex and the global hex.
- Plain-text previews use `String.previewPrefix(lines:)`, and image copies use `copyToClipboard(_: CGImage)` from LoomNative.
- A width or height Swift measured for a plan comes from the raw text in the document: `text.measure` equals `TextSystem.shapeAttributedText` and `text.size` equals `NSAttributedString.size()` for the same system font. Fixtures that pin a width can keep passing it.
- A caption a library shaped as host text from a string and an `NSFont` (a `{width, height, spans}` record with a `host` span) becomes the same record built in the document: `text.measure(title, ["size": 13, "weight": "medium"])` for the size and one span with `size`, `weight` and `color`, so the component that draws it keeps its signature. Derive it with a `let` in the screen body or a `func`, not in an `on change` handler: mocks and `loom shot` start from the scenario state without a change, so an assigned caption stays empty there.
- `NSFont.normal/medium(.text)` and `presentation.fonts` are the theme's font, which a skin can change (tdesktop's is Open Sans), so a bare `["size": 13]` measures the wrong face under it. Measure and draw them with the host style the app registers, `["style": "appText"]` or `["style": "appText", "weight": "medium"]` in both `text.measure` and the span; without a host (tests, `loom shot`) the style falls back to the system font at 13.
- `generateImage` in a library counts as native drawing, so a colour swap that needs it is not a fix.
- A colour record built from a `CGColor` comes from `LoomColorComponents.srgbaRecord`, and a bundled marker sticker tinted with a `CGColor` from `InlineStickerItemLayer(tintedEmoji:tint:)`. Pin the new values to the `NSColor` ones in a test.
- A one-line measurement Swift still needs (an emoji rect, a pill label) comes from `TextSystem.shapeSpans` with a `FontSpec`, which resolves through the same host fonts as `NSFont.normal(_:)`.
- Span host text has no letter spacing (`.kern`) or spoiler runs yet, so text that needs them still shapes an `NSAttributedString`.
- Host text a library pre-shaped from its own colour choice becomes a record the document builds with `text.measure` in the host style and an ink it picks itself (a token or hex), so contrast picks and fit widths live in the document (`stars.gifting.confirm`).
- Highlighted or classified text hands the document its token ranges and kinds, and the document maps each kind to an ink and builds the spans with `textRuns` (Instant View code blocks).

## Target layering

- **Feature documents and libraries are platform-neutral.** A `.loom` document holds the UI and its logic. Its library reads TelegramEngine data and runs side effects, and returns `Value` records made of strings, numbers, tokens and ids. It imports `Foundation`, `LoomCore`, `TelegramCore` and `SwiftSignalKit`, never AppKit.
- **The platform layer is thin and native:**
  - `Telegram-Mac` (launch, hook installers, AppKit bridges, the main menu bar);
  - `TelegramShare` (the share extension, its own process);
  - `LoomNative`, `LoomAppKit`, and the Loom hosts in `InputDataUI`;
  - the XPC services (`Telegram-Mac/<Name>Service`) and their clients (`packages/<Name>XPC`);
  - native slots: text input, media and video players, camera and screen-capture previews, Lottie and animated sticker players, Metal glass and shaders, WebKit, SwiftMath.

## Allowlist policy

`tools/lint-native-ui.allow.json` lists what is native by design. Each entry has one selector and a one-line `reason`:
- `class`: one class;
- `extends`: every class whose superclass chain contains a type;
- `path`: one file, or a folder ending in `/`. A `*` matches within one path segment.

`patterns` limits an entry to some patterns, and `class` and `extends` entries must name `view-subclass` or `legacy-controller`. `"tints": true` (with `patterns: ["generateImage"]`) matches only calls that tint or compose existing images.

These are allowed:
- text input (`NSTextView`, `NSSecureTextField`, the composer and the Loom input controls);
- media and video players, the camera preview and the screen capture preview;
- Metal glass and shader views;
- Lottie and animated sticker players;
- SwiftMath;
- the app's main menu bar and the status item menu;
- system panels (`NSOpenPanel` and the like, which the lint doesn't count);
- the XPC services and render infrastructure;
- the Loom hosts.

In TelegramTheme, icon generation that colours an existing asset with the palette is allowed. Icons and badges drawn from code (ellipses, paths, text) are still counted: they become SVG assets coloured through the theme.
`renderThemeArtwork` (`TelegramTheme/GradientDrawing.swift`) is that path: each layer is an SVG shape rasterized once per size and scale as a mask and filled with a palette colour, or an existing image. Its pixels match CG fills at 1x and 2x. SVG gradients (up to 4/255) and 1 pt strokes at 1x don't match CG, so those still draw with CG; text badges need the document's `Text`.

Not allowed: a view kept native because it is hard to move or because the engine lacks something. Improve Loom instead. Prefer the narrowest selector (class, then extends, then file, then folder). Any entry that falls outside the kinds above needs the owner's review. The lint lists entries that match nothing; delete them.

## Git checks for new native drawing and views

`tools/lint-native-ui --ci` checks changed Swift sources against the merge request or push base in CI and against `HEAD` locally. Pass `--base <revision>` to select another revision or `--staged` to check the index. The working tree check includes untracked Swift files. These gates include LoomNative, LoomAppKit and labs. They exclude tests and the external Loom engine.

- New NSView uses, aliases, subclasses and constructors are forbidden. A use is keyed by its enclosing declarations, so moving a type to another file (deleted or not) in the same change passes, while re-homing code under new type or function names counts as new uses. Code that only drives views for the engine (page transitions, stage motion) belongs in `packages/Loom`, next to `LoomNavigationStage`.
- The number of calls to the free `generateDisplayImage` function may only decrease or stay unchanged in each file. Deleting a file allows its existing calls to move within the same source directory, up to the deleted count. The check follows local `let` and `var` function aliases and recognizes calls qualified with `LoomNative`. It skips declarations, comments, literal text and methods such as `context.generateDisplayImage()`. Use a Loom component for UI artwork.

Neither the allowlist nor a baseline update can waive these checks. JSON reports violations in `new_nsviews` and `new_generate_display_images`.

The budget is per file and per site (owner, binding, word), so a move that writes `NSView` anywhere new fails, even when it deletes a view:
- a new conformer of a protocol whose requirement is typed `NSView`, such as LoomNative's `NavigationHeaderContent.navigationView`, the way `CallNavigationLoomContent` hosts `calls.navigationbar`;
- a base-class constructor (`NavigationHeaderView(header)`) in place of the deleted subclass's;
- the same line moved to another file or package.

Before porting a native view that a LoomNative slot holds (navigation headers, table rows), find a host that already conforms, or ask the owner for a shared Loom host first.

A constructor counts wherever it moves, so swapping a subclass for its base class (`TagPreviewBackground(frame:)` → `LoomWallpaperView(frame:)`) or moving a constructor to another function fails even though the total shrinks. Delete the view instead of collapsing it into its base.

## Baseline

`tools/lint-native-ui.baseline.json` holds a ceiling per file and pattern. The owner approved this policy on 2026-12-17:
- `--ci` fails when a file goes over its ceiling for a pattern in the **native UI** group: `view-subclass`, `legacy-controller`, `generateImage`, `draw-override`, `ca-animation`, `layer-animation`, `menu-alert-popover`. Its output points here.
- Growth in the **platform** group (`appkit-import`, `appkit-value`, `cg-drawing`) prints a warning with each file and line and exits 0. Splitting a Swift file adds an `import AppKit` per new file without building anything new natively, so this growth must not block the Swift → Loom migration. It is still work to move.
- After a move, run `--update-baseline` to lower the ceilings to the current counts. It never raises one.
- `--update-baseline --accept-new` records uses that moved to another file (a rename or a split) and refuses to let any pattern's total grow.
- `--accept-growth` is the only way to raise a ceiling, and only for growth the owner approved. It sets the baseline to the current counts and prints every ceiling it raised and every pattern total that grew. It can't waive new NSView uses or `generateDisplayImage` calls.

## Porting notes

- `Particles` cells render at the backing scale. A `CAEmitterCell` that drew a 2x image with `contentsScale` 1 needs twice its `scale` in Loom. `colors:`/`times:` become the cell's colour-over-life behaviour. A Loom emitter freezes in place while its window is not key, occluded or miniaturized, like the media view it replaces stopped on `playable`.
- A legacy controller subclass that only changes behaviour for one chat mode folds into its base: the decisions (which tooltip, where to return, what text) go to a small policy document the base asks with raw flags (`chat.screen.mode-policy`), and the subclass's overrides become mode checks around side effects.
- A CA animation on a layer that stays native becomes keyframes on a zero-size carrier in a small motion document, set by an event: `LoomHostMotion` plays it from packages that depend on `InputDataUI`, the engine's `LoomKeyframePlayer(bundled:bundle:)` from any package with the Loom screens plugin (`hosted.row.motion`, `peer.spawn.motion`). The mirror moves `x`, `y`, `scale`, `rotation`, `opacity`, `cornerRadius`, `blur` and the mask tracks, and multiplies opacity by the layer's own, so give a layer that fades in model opacity 1. Use `LoomHostedKeyframes.run` for a document's absolute position, bounds, gradient or colour tracks. Use `sequence` with decoded frames for discrete contents. See `loom docs hosting-windows`.
- For local vector coordinates use `Path(d).contentMode("original")`. A zero-length segment used to anchor a fitted path draws an extra dot with round caps. Keep a single concrete root around conditional children when applying keyframes to the whole component. Confirm tracks on a rendered host because a timeline can have the right values without a layer to animate.
- For an image-only API, bind a document to `LoomArtwork` and render the same surface through `LoomLayerSnapshot`. Resolve the shared components after the skin refresh and keep raw media in an image source. Use `.shadow(path: false, …)` for the composed alpha of an image or group. Reserve the blur and offset in the document bounds and check the result at both 1× and 2×.
- A static fixture can leave a native slot empty even when the motion document is correct. Check the bound layers in XCTest. Run the workspace test scheme named for the test target (`<Target>Tests`). A package scheme can report a successful test build with an empty `TestConfigurations` array in the `.xctestrun` file. Verify that the test bundle was built and that XCTest ran the selected cases.
- CG that clips to a shape and then strokes or fills up to the same edge antialiases that edge twice, so it is darker than one path mask. Put the even-odd `mask(path:)` on an inner view and the clip shape as `mask(path:)` on its wrapper; each fill drawn under the clip is one such pair (the wallpaper `WallpaperCheck` matches its old bitmap within 1/255).
- Layout snaps `Rect` frames to backing pixels, so a 1.27 pt plus arm drawn as a capsule `Rect` comes out 1.5 pt. Draw thin strokes at fractional widths as `mask(path:, stroke:, cap:)` in the element's own points.
- A host view that only clips hosted natives to a band of the screen (under a header, above a composer) goes when the document gives the `ScrollView` that band as its frame with `.margin`. With `hostedViewsFollowScroll` (the screen default) the scroll's container clips hosted views to the scroll's frame. `.padding` keeps the frame full-size and clips nothing.
- A native drop-target view becomes `.dropKinds(…)` with `.onDropHover`/`.onDrop`. Only the innermost accepting view under the pointer and its accepting ancestors are targeted, so a card that reacts together with a screen-wide zone goes inside the zone, not next to it. Native text fields keep drags over themselves.
- `Particles` cells render at the backing scale. A `CAEmitterCell` that drew a 2x image with `contentsScale` 1 needs twice its `scale` in Loom. `colors:`/`times:` become the cell's colour-over-life behaviour. A Loom emitter keeps running in a window that is not key, where a `LoomMediaContent` stopped on `playable`.
- A host view that only clips hosted natives to a band of the screen (under a header, above a composer) goes when the document gives the `ScrollView` that band as its frame with `.margin`. With `hostedViewsFollowScroll` (the screen default) the scroll's container clips hosted views to the scroll's frame. `.padding` keeps the frame full-size and clips nothing.
- A native drop-target view becomes `.dropKinds(…)` with `.onDropHover`/`.onDrop`. Only the innermost accepting view under the pointer and its accepting ancestors are targeted, so a card that reacts together with a screen-wide zone goes inside the zone, not next to it. Native text fields keep drags over themselves.
- Loom centres text in its own line box, 1 pt higher than centring CoreText typographic bounds. For a badge drawn as `(size - bounds) / 2`, `.padding(top: 2).textAlign(.center)` on a fixed-height `Text` gives the same pixels. Prove it with a CoreText script (`setShouldSmoothFonts(false)`) against `loom shot`.

## Order of work

Batches go in this order: the screens people see every session first, then by how much native UI is left. Counts are from 2026-12-16; `--packages` prints the current ones.

| # | Batch | Native UI | Main work |
|---|---|---|---|
| 1 | `ChatListUI` | 92 | 28 views, 6 controllers (`ChatListController`, `PeersListController`, `SearchController`, …), 46 animations, 11 `generateImage`; plus 79 library values |
| 2 | `ChatUI` views and controllers | 78 | 55 views, 7 controllers (the `ChatController` family, `InstantVideoPIP`, `ForumSidebarController`), 12 `generateImage` |
| 3 | `ChatUI` animations | 94 | 24 CA animation objects and 70 layer animations become document motion |
| 4 | Message rows: `ChatDrawnRows`, `ChatMessageContent`, `ChatCompactRows`, `HostedRows` | 105 | 32 `generateImage` become `Svg`/`Path`, 25 views, 43 animations, 46 CG drawing |
| 5 | Composer: `ChatInputPanel`, `InputView`, `InputTextView` (the NSTextView input stays) | 54 | 21 views, 22 animations, 8 `generateImage` |
| 6 | `ChatHeaderPanels` | 34 | 23 views; plus 25 library values |
| 7 | `StoriesUI` | 108 | 29 views, 65 animations, 12 `generateImage`; plus 76 library values |
| 8 | Profiles: `PeerInfoUI`, `ShortPeerRow`, `AvatarUI` | 85 | 41 views, 24 animations, 18 `generateImage`; plus 101 library values |
| 9 | Theme icons: `TelegramTheme` and tint-only calls everywhere | 36 + 42 | drawn icons become SVG assets coloured by the theme; tint-only `generateImage` calls become theme icon keys |
| 10 | Library values and imports, all packages | 954 values | `NSColor`/`NSFont`/`NSImage`/`NSAttributedString` in 152 library files (StarsUI 225, PeerInfoUI 101, ChatListUI 79, StoriesUI 76, WalletUI 74, FeatureScreensUI 74) become tokens, hex and ids. About 156 files import Cocoa or AppKit without using an AppKit type and switch to `import Foundation` |
| 11 | `GalleryUI` | 31 | 12 views (the players stay), 16 animations |
| 12 | `FeatureScreensUI` | 46 | sidebar, empty chat, file panels: 18 views, 2 controllers, 15 `generateImage` |
| 13 | `SettingsUI`, `DataUsageUI` | 34 | 12 views, 2 controllers, 13 `generateImage` |
| 14 | `InlineStickerLayer` (the players stay) | 27 | 11 views, 11 animations |
| 15 | `WalletUI` | 63 | 26 views, 17 `generateImage`, 18 animations |
| 16 | `StarsUI`, `PremiumUI`, `UniqueGiftBackground` | 48 | 20 `generateImage`, 19 animations |
| 17 | Calls: `CallsUI`, `GroupCallScreenUI`, `PrivateCallScreen`, `CallVideoLayer` (video surfaces stay) | 50 | 31 animations, 12 views |
| 18 | `AIAssistantUI` | 43 | 32 animations, 10 views |
| 19 | `EntertainmentUI`, `PreviewSenderUI` | 34 | 18 views, 13 animations |
| 20 | `InputDataUI` (legacy views next to the hosts) | 29 | 14 views, 14 animations |
| 21 | `Telegram-Mac`, `TelegramShare` | 38 | app-shell and plugin-host controllers (`MainViewController`, the `TelegramLoomPlugin*` controllers), share extension screens |
| 22 | `SceneEffects` (Metal stays) | 37 | done for the Premium scenes: `scene.premium.star` and `scene.premium.particles` are Loom3D documents; the remaining effects draw with Metal |
| 23 | Editors: `ImageCanvasUI`, `AvatarEditorUI`, `RichTextEditorViews`, `QrStudioUI` | 80 | 98 CG drawing, 27 views; the editor canvases are the largest native surfaces left |
| 24 | `OnDeviceSpeech`, `TelegramMedia`, `WebAppUI` | 51 | waveform and recording views, media cells, web hosts (WebKit stays) |
| 25 | The rest | 77 | `ChatCore`, `LockdownMode`, `NewsUI`, `AuthUI`, `InstantPageRendering`, `TelegramUtils` (the `TelegramGenericViewController` bases go with their last subclass), … |

Each batch:
- moves the native UI into documents and slots;
- runs `tools/lint-native-ui --update-baseline`;
- commits the lower baseline together with the move.

A batch that has to grow another pattern is not done. A view that moves to a document also takes its imports and library values with it.
