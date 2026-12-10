# Loom in Telegram: language notes

The embedded engine reference (`loomc docs language`, [language.md](../../packages/Loom/Sources/LoomCompiler/Docs/language.md), [shaders.md](../../packages/Loom/Sources/LoomCompiler/Docs/shaders.md), [screens.md](../../packages/Loom/Sources/LoomCompiler/Docs/screens.md), [agents.md](../../packages/Loom/Sources/LoomCompiler/Docs/agents.md)) is generic: it describes the engine and says "the host" where Telegram decides. This page is the Telegram side: which app classes back a Loom view, which app APIs a screen host uses, the Telegram prelude and libraries, and the legacy TGUIKit/GeneralRows control each Loom view or modifier replaces when you move a screen. Sections follow language.md. Engine design docs: [github.com/TelegramMessenger/Loom/tree/main/docs](https://github.com/TelegramMessenger/Loom/tree/main/docs).


Many entries below name the TGUIKit, GeneralRows or InputDataController class that a view or modifier matched when it was built. Those classes are mostly deleted; the names stay only to explain why a metric or behaviour is what it is. Write new markup from the rules, not from the legacy names.
## Screens, overrides and tools in the app

- Bundled screens are `packages/<Package>/Sources/<Package>/Loom/<id>.loom`, compiled at build time by `LoomScreensPlugin` (the `loom-screens` tool in `packages/LoomTelegram`) or by hand with `tools/loom/compile-screens.sh`, which skips module-only files.
- The Telegram host profile (prelude, libraries, strings) is in `packages/LoomTelegram`; use `loomc-telegram` (`packages/LoomTelegramCLI/Sources/loomc-telegram`) when you need the Telegram prelude and libraries on the command line. `tools/loom/loom docs prelude` and `tools/loom/loom docs libraries` print them (the engine's bare `loomc` has neither); the prelude reference is [prelude.md](../../packages/LoomTelegram/Sources/LoomTelegram/Resources/prelude.md).
- Debug builds read overrides from `~/Library/Application Support/Telegram Loom Screens/<id>.loom` (with `<id>.default.loom` written next to it and `components.loom` compiled with the Telegram prelude). Overrides written through the app's tools are signed; outside Debug the app ignores unsigned files.
- In a Debug app, ⌘⌥L opens the front screen in the Loom editor.
- `loom_strings` searches `Telegram-Mac/en.lproj/Localizable.strings`.
- "Untrusted" documents in Telegram are widgets in messages and plugin content; overrides and agent documents are `user`; bundled screens are `app`. Only bundled screens may use custom `shader` blocks.

## Document modules

- The app's bundled screens are compiled by `tools/loom/compile-screens.sh` (the `loom-screens` tool behind the LoomScreensPlugin build step); module-only files in a package's `Loom/` folder are skipped.

## Libraries and handlers

- `ui`, `store`, `account`, `navigate` and `telegram` are Telegram host libraries (`packages/LoomTelegram/Sources/LoomTelegram/Resources/TelegramLibraries.json`); `loom_docs libraries` lists them with access levels. `ui.pass()` calls `LoomView.passEvent()`.
- `ui.confirm(event, title, text, button, destructive, cancel)` replaces legacy `verifyAlert`; a nil title shows the app name. App example: `Button(l10n("LogoutOptions.LogOut")) { ui.confirm("logoutConfirmed", l10n("Account.Confirm.Logout"), l10n("Account.Confirm.LogoutButton"), true) }` with `on logoutConfirmed() { account.logout() }`.
- Source example from the app: `state canAddAccount = true from account.canAdd()`.
- `store` keeps a document's data in the account database (Postbox) under the namespace the host gives the screen, widget or document.
- `on fieldKey(name, id, send)`: `send` follows the app's send-key setting (Settings > Chat > send with Cmd+Return, legacy `checkSendingAbility`). It replaces InputDataController's `returnKeyInvocation`/`deleteKeyInvocation` with `currentFirstResponderIdentifier` (used by `poll.newtodo`: Backspace in an empty item deletes it, Return on the last item adds one).
- `on paste(id, text)` replaces legacy `window.pastehandler`. `on swipe(direction)` replaces a legacy local `.swipe` event monitor (`wallet.collectible`).
- Meta keys are read by `LoomScreenController`, `LoomModalController` and `LoomScreens` in `packages/InputDataUI`:
  - `presentation = "popover"` shows the screen as TGUIKit popover content.
  - InputDataController equivalents: `alwaysActiveHeader` → `meta headerActive = true`; `updateDoneValue` → `meta doneState`; a legacy list updated with `animated: false` → `meta structuralAnimation = 0`.
  - `returnKey`/`done` and the send key: a Return without the user's send-key modifier (Settings > Chat > send with Cmd+Return) runs neither while any text field has text, as InputDataController does.
  - `barButtons` is legacy `EditableViewController`'s `StackedBarView`; `"menu": true` runs the handler on mouse down like a legacy `contextMenu`. The default text style is the stacked-bar title font.
  - `sections` draws the `ui.sections` bar (InputDataUI: `SegmentFitBar` with 32 pt padding, as the deleted TGUIKit `CatalinaStyledSegmentController` of legacy `SectionViewController` screens) unless the host sets `sectionsBarFactory`. The Swift host passes one child `ViewController` per title in `LoomScreenController.sectionControllers` before the view loads (another Loom screen or a legacy controller); they are shown in a `SectionViewController`.
  - `sensitive = true` also makes `LoomScreenController.currentState` (what the Debug editor opens with) empty.
  - `priority`: a pane that `MajorNavigationController` shows as its empty controller sets the priority of the navigation's Escape, Return, Left and Right handlers; `widget.emptychat` keeps legacy `"medium"`.

## Views

- `Pager` is TGUIKit `SectionViewController` inside a document (spring m 3, k 1000, c 500, 0.4 s, as SectionViewController). `.onPage` matches `selectorPositionHandler`. `LoomScreenController` turns the navigation swipe-back off while `LoomView.pagerBlocksSwipeBack` is true (legacy `supportSwipes`).
- `ScrollView(.horizontal)` and `List(.horizontal)` replace TGUIKit `HorizontalTableView` (with `HorizontalRowView` columns); `reveal:` matches TableView `.center` scrolling with `toVisible`; `justify: .center` is `ScrollableSegmentView`'s autoscroll (clip-view spring).
- `Image`: no frame = TGUIKit `sizeToFit`; `contentMode` fit/fill/center/stretch = `contentGravity` `.resizeAspect`/`.resizeAspectFill`/`.center`/`.resize`; `slice` = `SImageView` (`hardEdges()` matches the NSView layer); `nine` = `NinePathImage` pixel for pixel; `crossfade()` = `ImageView.animates`; `checkmark(...).selected(...)` = `SelectingControl` (`animateScaleSpring(center: true)`).
- Telegram prelude: `Switch(on:, enabled:)` wraps `Toggle`; `Checkbox` and `Radio` are `Image(...).checkmark(...)`.
- `Button("title")` is styled like the app's filled `TextButton`.
- `Toggle` is the native TGUIKit `SwitchView` in the app (glass lens on macOS 26). The native switch takes `offTint`/`disabledTint` (legacy `SwitchViewAppearance(stateOffColor:, disabledColor:)`), with `tint` as the on colour, only when one of the two is set. The admin rights switches use `.offTint("red").disabledTint("secondary@0.6")`. A click flips the native switch itself; `.controlled()` (prelude `RowSwitch`/`SwitchRow(controlled: true)`) keeps it where it is until `value` changes, for a host that decides first (passcode, permissions, bot rights); the `onChange` `newValue` is then the requested value.
- `Slider` modes: `lineWidth:` = TGUIKit `LinearProgressControl` slider; `vertical: true` = `HorizontalSliderControl` (the volume popover: `Slider(value: $volume, step: 0.1, vertical: true).padding(h: 6, v: 11).frame(width: 30, height: 100).clip()`; legacy clips the knob's shadow to the control and places the knob at fractional pixels); `knob:` = ImageCanvasUI `EditVideoSliderView`; `.linear([...])` = `LinearProgressControl` progress and seek bars.
- `StepSlider` is the native LoomNative `SelectSizeControl` in the app.
- `Spinner` = TGUIKit's activity indicator; `RadialProgress` = TGUIKit `RadialProgressView` (same Core Graphics code, pixel-identical; `iconOffset` = `iconInset` left − right, top − bottom; `animated: false` = legacy `state =`; `cutout: true` is what outgoing bubbles use); `InfiniteProgress` = `InfiniteProgressView`; `VoiceBlob` = `VoiceBlobView`.

- Loom replacements for legacy controls (what to use when moving a screen): `Waveform` = ChatUI `TrimWaveformLayer`; `StoryRing` = AvatarUI `AvatarStoryIndicatorComponent` (the ring of `AvatarStoryControl`, same Core Graphics code; its `loading` dashes are the story viewer's opening dashes); `FireTimer` = TGUIKit `FireTimerControl` (with `disc:` it is the invite link row's state disc); `TimePicker` = TGUIKit `TimePicker`; `ColorPicker` = TGUIKit `WallpaperColorPickerView`; `CodeField` = TGUIKit `CodeEntryControl` (login and email codes); `PieChart` = TGUIKit `PieChartView` (DataUsageUI storage and network usage); `Chart`, `ChartPreview`, `ChartLegend` replace GraphUI; `Segments` replaced the deleted TGUIKit `FilledGlassSegmentView` and, with `overlapping: true`, the deleted `GlassSegmentView`; `SearchField` (`LoomSearchView`) = TGUIKit `SearchView`; `TokenField` (`LoomTokenizedView`) = TGUIKit `TokenizedView`.
- `StoryRing`: the story viewer's open animation starts from the avatar, never the ring: hand `StoryInitialIndex.takeControl` the avatar element through `LoomView.interactionView(id:)` (a Loom `Image`) or the native avatar view.
- `FireTimer`: `LoomFireTimerView` has `FireTimerControl`'s API, so native AppKit code in the app can swap it in. `sparksWhilePaused: true` reproduces the beta build's FireTimer spark timing, motion and fade.
- `CodeField`: `ui.shake(id, true)` is legacy `invoke` with a short code.
- `Segments`: in the app the capsule is the hosted TGUIKit `LiquidGlassView` and the press lens is TGUIKit `GlassSelectionLens`; the pill slides on the TGUIKit 0.4 s spring.
- `TextField`: in the app `.textField` maps to InputDataUI's `LoomInputControl`, a `TGModernGrowingTextView` (or a secure field). `.allow` = legacy `allowsReplacementText`; `.rich(...)` uses the app's `UITextView` with `InputTextDataRowItem`'s metrics, and the prelude's `RichInputRow` wraps it. `.prefix(...)` = `InputDataRowData(defaultText:)`, written `InputRow(…, prefix:)` in the prelude (for example `"t.me/"`); `.suffix(...)` = `InputRow(…, suffix:)`, the Create Bot username ending (`"bot"`). Both work only in the app field.
- `SearchField`: `.tint(color)` = legacy `pickerSearchTheme(black: true)`; `onFocus` = legacy `SearchInteractions`; `.loading` = `isLoading`. The prelude's `SearchRow` wraps it.
- `Media` names in Telegram (the media factory is `LoomScreenController.media`, set on `LoomView.media`; players are the app's own views, same pixels, playback and pausing as legacy):
  - `lottie:<LocalAnimatedSticker>` loops; `lottie:<name>:once` plays once and stops on the last frame, tinted with the element's `.color(...)` when set; `lottie:<name>:tint` loops with the whole animation tinted by `.color(...)` (legacy `LottieColor(keyPath: "")`); `lottie:<name>:still` shows the first frame (`.framesCount(1)`), and `lottie:<name>:still:tint` draws that first frame synchronously, tinted by `.color(...)`, with the sticker not paused by the window (the live reaction amount star: `Media("lottie:star_currency_new:still:tint").color(.white)`). Example: `Media("lottie:business_hours").frame(width: 120, height: 120)`.
  - `emoji:<custom emoji file id>`.
  - `sticker:<fileId>`: an account sticker the screen's library handed over; `LoomStickerFiles.register(file)` (InputDataUI, `LoomScreenController.stickerFiles`) returns the name, and `ui.popover(anchor, "sticker", event)` replies with one. Drawn by legacy's `StickerMediaContentView`, fitted to the box and playing while visible in the key window. `:still` shows its first frame, `:play` plays regardless (a tile does `Media("\(s):\(playing ? "play" : "still")")` with `.onHover { playing = hovering }`), `:inline` is `InlineStickerItemLayer`, as a row's 25 pt sticker value. An unknown id leaves the box empty.
  - The prelude's `Card` is a rounded clipping container that masks `Media` at its corners.
- `.onMove` = legacy `TableView` resort range; `.moveDisabled(cond)` = `resortRange` (Username, Edit Bot Username: only the active usernames move); horizontal `.onMove` = `HorizontalTableView` resort; `.onMove(hold: true)` = TGUIKit `ScrollableSegmentView`'s tab drag (`Control`'s long press); horizontal chip rows = `HorizontalTableView` with a clear table (profile gift collections), whose All and Add chips (legacy `resortRange: 1 ..< count - 1`) are `.moveDisabled(true)`.
- Reorderable rows: put the prelude's `RowSeparator()` after the row (`if i < count(list) - 1`), as legacy rows own their bottom border.
- `.sticky(cond)` = legacy `TableView` stick class (`TableStickItem`); `.sticky("fixed")` = `isFixed`.
- `.elastic`: the chat list's archive reveal and pull-to-refresh read the stretched offset unchanged.
- `.reveal(...)` = legacy `RevealOptionsController` (chat list, news rows) with `RevealMotion`; `style: "pills"` is the news rows' style; `fill: true` is the archive action.

## Properties and modifiers

- `.muted` is the app's `listGrayText` (#6d6d71 in the day theme), darker than `.secondary`.
- `"red.darker"` / `"accent.lighter"` are TGUIKit `NSColor.darker()` / `lighter()` of the token (HSB brightness ×0.85 / ×1.15).
- `ceilShares()` matches TGUIKit `DraggingView` cards, which take `ceil((height - insets) / n)` each.
- `pixelCenter()` matches TGUIKit `floorToScreenPixels` centring; `pixelCenter("round")` matches TGUIKit `centerY` (`round((H - h) / 2)`), e.g. the copy button of a GeneralRows value row.
- Every TGUIKit `View` uses the continuous corner curve: match it with `cornerRadius(r, curve: "continuous")`.
- TGUIKit `BadgeNode` count badges are `cornerRadius(height / 2, curve: "drawn")` (0 px difference to BadgeNode, digits included). `curve: "drawn"` also matches a TGUIKit `View` that fills a clipped path with `CGContext.round`, and the `ScrollableSegmentView` selector during size animations.
- `cornerRadius(n, curve: "path")` matches how `GeneralRowContainerView` rounds a card with its `CAShapeLayer` mask (radii scaled like `CGPath(roundedRect:)` and the per-corner mask arcs).
- `shadow(..., path: false)` matches a TGUIKit layer shadow without a `shadowPath` (glows).
- `gradient(start: [0, 1], end: [1, 0])` runs bottom-left to top-right, like the premium gradient.
- `gradient(type: "wallpaper", phase:)` is TGUIKit `AnimatedGradientBackgroundView` (chat wallpaper): the morph equals `animateEvent(.animated(duration: 0.5, curve: .spring))`; the app steps `phase` down by one per event. Two colours = TGUIKit `BackgroundGradientView`; `pattern:` = `BackgroundView`'s pattern image; `canvas: "screen"` = `PreviewRowItem` (a `BackgroundView` sized `table.frame.size` inside a card).
- The Telegram prelude's `Wallpaper()` is `gradient(type: "wallpaper")` without `colors`: it draws the theme's chat background.
- `gradient(space:, samples: 8)` reproduces `PeerInfoCardAppearance.updateCard`: 8 samples of the profile backdrop across each card, the host table calling `setGradientSpaceOffset` on scroll.
- `gradient(type: "shimmer")` is TGUIKit `ShimmerView` / `ShimmerLayer` / `ShimmerEffectView` (`beginTime = 1` phase lock; `ShimmerEffectView` doubles `base` inside the band; `ShimmerLayer` without a background = third colour `"clear"`; `static: true` = `isStatic`; `within:`/`at:` = `updateAbsoluteRect(_:within:)`; `outside:` = legacy `backgroundColor` foreground with the shape cut out). The Telegram prelude wraps it as `ShimmerBlock(radius: 4, background:, color:, shine:, fill:, band:, vertical:, within:, at:)` and `Glare(radius: 0, curve:, color: "#ffffff@0.3")`.
- `blur(radius)` uses the same filter as TGUIKit `ee2_makeBlurFilter`.
- `mask("shimmer")` is TGUIKit `TextView.setIsTextShimmering` (the "thinking" text). `mask("pending")` is WalletUI `WalletPendingAmountShimmerView`.
- `mask("row")` / `mask("thumb")`: the Telegram prelude `Row` carries `mask("row")` and `RowIcon` is the `mask("thumb")` icon, so a coloured row thumb dithers exactly like a `GeneralRowContainerView` thumb in a non-sRGB window (TGUIKit windows default to sRGB, where nothing is dithered).

- `backdrop(material: "window")` (and `hudWindow`, `titlebar`) reproduces TGUIKit `VisualEffect` (the stripped within-window material, its `bgColor` tint layer black at 0.2); the chat topic separator pill uses `hudWindow`/`titlebar` in dark and light themes. `material: "light"` is SettingsUI `DockIconRowItem`'s panel; `ultraDark` is InlineMediaGrid's sensitive and paid pills; `dark` is the 1:1 call's backdrop under the full-window video.
- `backdrop(material: "variableBlur", fade:, edgeSize:)` reproduces TGUIKit `EdgeEffectView` (`VariableBlurEffect`) and its edge curve; `fade: "bottom"` is legacy edge `.bottom` (a top bar).
- In Telegram, `LoomUIContext.makeGlass` returns TGUIKit `LiquidGlassView`, so `.glass` is that native view. Its modes: liquid glass, the blur fallback when the app's `System.liquidGlass` setting is off, a solid fill when blur is off too. The default tint is the palette background (`listBackground` for `appearance: "chrome"`'s lightness test). `appearance: "chrome"` is the TGUIKit modal chrome look (ModalHeaderView buttons, the ModalInteractions glass cancel, tinted with darkPalette/whitePalette).
- `glass(interactive: true)` is `ImageButton.setGlassEffect`'s `GlassTouchEffect` (the press spring and stretch use legacy's aspect formula); a blending group forwards the press as `GlassTouchEffect.additionalGlassEffectView` does. `ancestorPress: true` is `ImageButton.setGlassEffect(size:)` springing the whole button.
- A glass view never clips, as TGUIKit `setGlassEffect` sets `masksToBounds = false`. `glass(clip: true)` reproduces a legacy view that masks its `LiquidGlassView` to bounds (TGUIKit `UpdateTabView`, the main window's update capsule).
- `glass(look: "baked")` is used by the gift cards, price pills, badges and ribbons.
- In Telegram, `LoomUIContext.makeGlassGroup` is TGUIKit `GlassContainerView` (`NSGlassEffectContainerView` with liquid glass). The prelude's `GiftRow` uses `glassGroup(spacing: 0)`.
- Blending `glassGroup(spacing: 5)` stacks members in document order, while legacy glass containers use add order: a ported screen must order overlapping members to match legacy. The chat header adds right, center and back in that order; the chat input adds the bot menu after voice. `glass(fadesOut: true)` is legacy `mergeGlassOnRemoval` (the header's panel glass).
- The field-merge composition (component lab) uses the 0.5 s chat-input Bézier (0.35, 1.35, 0.5, 1) on the text and voice ghosts in merging mode.
- The shipping chat header is one rendered root document, `chat.header.stack`: the back, title pill, right cluster, panel stack and inline pinned bubble are members of one blending group (spacing 5, added cluster, pill, back, panels, pinned) whose content is the part components imported from the `chat.header.part.*.loom` modules, the same components each standalone `chat.header.<part>` screen wraps. The bar bubbles are `interactive` glass; the host presses the panel and inline pinned glass through `LoomView.pressGlass(id:transform:motion:)` so child controls keep their own press feedback.
- `particles(style: "spoiler")` is InlineMediaGrid `MediaInkView` (TGUIKit `MediaDustView`) with legacy's emitter, behaviours and attractors; legacy cut the pill holes 20 pt off. It plays while `WindowKeyObserver.isKey`. The prelude's `MediaSpoiler` wraps it.
- TGUIKit font mapping: `font(size: 20, weight: .bold, design: .rounded)` is `.avatar(20)`, `weight: .regular` with `design: .rounded` is `.roundTimer`, `monospaced().fontDesign(.rounded)` is `.digitalRound`, and `monospaced("digits")` is `NSFont.digits`.
- Without `lineHeight`, text keeps TGUIKit line metrics: the `Text` box height is exactly TGUIKit `TextViewLayout.layoutSize.height`, so don't add `padding(bottom: 1/2/3)` to match legacy text rows.
- `selectable()` behaves like a selectable TGUIKit `TextView`; `selectable("all")` is `TextViewLayout.selectWholeText` in legacy value rows.
- `smoothFonts()` is TGUIKit `TextView.smoothFonts = true` (as in `AppMenuRowView`). A legacy row built on `NSTextField` labels is `Text(t).smoothFonts().textAlign(.center)` in the label's frame (forum.settings display modes: 0 px difference).
- `strikeStyle("legacy")` draws the strikethrough like TGUIKit `TextView`.
- `lineBreak(.middle)` is `TextViewLayout` with `truncationType: .middle` (channel and file names); `lineBreak(.balance)` is WalletUI's `walletMeasureBalanced`.
- `markdown()` follows legacy markdown descriptions; `markdown(["link": "medium"])` is `MarkdownAttributes(link:)` with a `.medium` font ("[Telegram Premium]()" in the story viewers' empty state); `markdown("links")` is `.markdown` with `detectBold: false`. `markdown()` on `Text(spans:)` matches `parseMarkdownIntoAttributedString`.
- Custom emoji follow TGUIKit `TextView` embedded items. The app's image source answers `lottie:<LocalAnimatedSticker>` (looping, `:once` plays once, `:still` stops on its first frame as `.framesCount(1)`) with `InlineStickerItemLayer` tinted with the text colour, so `Span("🤡").emoji("lottie:ton_logo")` is `.embeddedAnimated(LocalAnimatedSticker.ton_logo.file, color:)` (the clown gives the legacy slot). It never plays in Telegram's lite mode.
- Inline images are TGUIKit `TextInputAttributes.embedded` items with an image.
- Spoilers in text are TGUIKit `TextView` spoilers.
- `roll(...)` is WalletUI's `WalletDigitRoll(.fromZero(maxTurns:))` (the wallet transaction intro); `counter()` is the `WalletDigitRoll` morph on the wallet curve `(0.3, 0, 0.2, 1)`. TGUIKit `CounterView` (an image and the text 4 pt after it, no animation) is `HStack(spacing: 4) { Image(icon) Text(value).padding(top: 1) }`.
- Span `rounded()` is legacy `withDesign(.rounded)`; span `block: true` backgrounds are TGUIKit `generateAutoBlock`; span `quote` lays out as TGUIKit `TextViewLayout` lays out `TextInputAttributes.quote`, with the bar drawn as `drawBlockQuoteLine`.
- `placeholderLines(n)` is legacy `InputTextDataRowItem(fitPlaceholderHeight: true)`.

**Transforms and motion (Telegram host notes).**
- The chat history passes its row-update curve to row documents in the state slot `upd`; shared row components take it as a parameter (`.animation(m)`) so rows move with their bubble on animated updates.
- TGUIKit equivalents when porting: `scale(x:)` with `anchor(.leading)` is `CATransform3DMakeScale(s, 1, 1)` with `anchorPoint (0, 0.5)`; `animation` with `appear: "pixelSteps"` reproduces `SliderDotsControl`'s incoming dot; container `contentTransition` is TGUIKit's `contentView.animations = ["subviews": transition]`, default 0.18 s easeOut as `SliderView`; `contentTransition("flip")` is the card flip of `WalletReceiveController` (give the container `hardEdges()` where the legacy card is a plain view); the prelude `Slideshow` component wraps a `contentTransition` container in a clipped parent.
- `transition` mappings: `.bounce` is `animateAlpha(0→1, 0.2)` plus `animateScaleSpring(from: 0.1)` (selection circles, photo badges); `"bounce@0.5"` is the chat toaster's `animateScaleSpring(from: 0.5, duration: 0.3)`; `.slideLeading` is the delete button of an editing peer row; `grow` is `animateScaleCenter` + `animateAlpha`; `springGrow` is `animateScaleSpring`; `softGrow`/`softShrink` are `animateScaleSpring(..., bounce: false)` with `animateAlpha` (the prelude `ColorStrip` swatches and selection ring); `softGrowHold` is legacy `removeOnCompletion: false`; `"fade|shrink@0.01+x20"` is the chat selection check drifting right as it leaves (`animatePosition` +20). Header icon morph: `.transition("grow|shrink").animation(duration: 0.2, curve: "easeInOut")`; pending-request avatars: `springGrow|springShrink` with 0.4 s.
- `LoomNativeMotionControl` is how the 1:1 call's videos run `updateLayout(size:transition:)` on Loom moves; `LoomHostFramedControl` keeps a profile head's own collapse/expand frame code.
- Keyframe mappings: the indeterminate arc example is the legacy indeterminate progress arc; `keyframes(gradientColors:, duration: 9, repeat: true)` is the legacy aurora colour flow.
- `onSwipe` matches TGUIKit `SliderView.scrollWheel`; `onHover` matches `set(handler:, for: .Hover)`/`.Normal`; `onDoubleTap` matches a view checking `event.clickCount == 2` in `mouseUp` (`SelectionRectView`).
- `onScrub` phases map to TGUIKit `LinearProgressControl` callbacks: `"start"` = `startScrobbling`, `"move"` = `onLiveScrobbling`, `"end"` = `endScrobbling`, `"hover"` = `onHoverUpdated`.
- `LoomView.dragThreshold = 0` is set for the 1:1 call PIP (`call.peer`), so a 1 pt press-move-release re-snaps instead of swapping, as legacy views that move from the first `mouseDragged`.
- `zIndex` lifted-row example is the wallet's pending-transfer row.
- `aboveNativesInScrolls`: Telegram hosts opt in through `LoomScreens.make(..., aboveNativesInScrolls: true)`, which sets `LoomScreenController.aboveNativesInScrolls` and then the `LoomView` (embedded pages such as `LoomEmbeddedScreen`). The chat history sets `LoomView.liftsContentOverMedia` and `LoomView.mediaFollowsScroll`. `LoomView.passesThroughUnpainted` lets a row-wide document sit over a legacy avatar without taking its clicks or context menu.
- `hitThrough()` is legacy `isEventLess`: use it for an edge fade or other decoration drawn over a native table, so clicks reach the table.
- Drop targets: `dropKinds` replaces TGUIKit `DraggingView.registerForDraggedTypes`, `onDrop` replaces `performDragOperation`; the chat hides its input while `hovering`.

**State and behaviour (Telegram host notes).**
- `hardEdges()`: use it where a legacy NSView slides or scales to fractional positions (for example the selection pill of the deleted `CatalinaStyledSegmentController`).
- `cube(...)` is the story viewer's cube (`StoryListView` `initAnimateTranslate`/`translate(progress:)`).
- `preventsCapture()` matches TGUIKit `TransformImageView.preventsCapture` for protected chats, stories and gallery media.
- `pressScale(1.03)` is TGUIKit `scaleOnClick`, `pressScale(0.97)` is `scaleDownOnClick`; the pressed layer has no edge antialiasing, so scaled edges land on the same pixels as TGUIKit's.
- TGUIKit equivalents: `hoverColor` = `set(background:, for: .Hover)` (with `animates`); `hoverImage`/`pressImage` = `ImageButton.set(image:, for: .Hover/.Highlight)`; `hoverTint`/`pressTint` = `highlightHovered`/`autohighlight` on images and `TextButton.set(color:, for: .Highlight)` on text; `cursor` = `set(cursor:, for: .Hover)`; `pressOpacity(1)` = a button without `autohighlight`; `onLongPress` = `LongMouseDown`; a disabled `Button` = a control with `isEnabled = false`; `tapOnPress()` = `.contextSelector` rows; accessibility role `"sensitive"` = `isAccessibilitySensitive`.
- `onLongPress { ui.menu(…) }`: `ui.menu` comes from the Telegram `ui` library.
- Text menu: in Telegram, `LoomUIContext.textMenu` shows "Copy Selected Text", "Copy Link" over a link, and Translate, as on a legacy `TextView`; `LoomUIContext.copyText` writes RTF, in-app and string pasteboard types, as legacy.
- VoiceOver for tappable rows follows the semantics of the legacy rows (label/value/help, check box or radio for toggles, header prefix for duplicate labels).
- Telegram VoiceOver l10n keys for custom actions: `VoiceOver.Common.Previous`, `VoiceOver.Common.Next`, `VoiceOver.Common.SetPrice`.

## Expressions

- `utf16(s)` (`length`) counts UTF-16 units, the same way Telegram's server limits (captions, bios, names) count text; use it rather than `count` for those limits.
- `l10n` with arguments goes through `Localization.translate`, the same path as the generated `L` accessors, so a `…_other` key with a count picks `_zero/_one/_few/_many` by the current language: `l10n("AIAssistant.SafetyController.Folders_other", 1)` gives "1 Folder". Keys come from `Telegram-Mac/en.lproj/Localizable.strings`.

## Actions

- `emit("event", args…)` reaches the Swift host through `LoomView.onEmit` and, for screens hosted by InputDataUI, `LoomScreenController.onEvent`.
- Telegram prelude rows emit `open`, `toggle`, `disabled` and `menu` with their id; `Header` and `Footer` emit `link` with the clicked target.

## Rules for app screens

- Prefer Telegram prelude components so screens match the rest of the app; the host rejects an override that drops a `state` slot of the bundled screen.

## Physics (Loom2D)

- In Telegram, "untrusted documents" in the physics limits are message widgets (200 bodies, 30 fps, 4 ms frame budget).

## 3D scenes (Loom3D)

- In Telegram, untrusted 3D model files (glTF, USDZ, OBJ from plugins or messages) are parsed only inside the sandboxed `ModelPreviewService` XPC (packages/ModelPreviewUI, `ModelPreviewRemote`); the app hands the validated payload to Loom3D (`Loom3D.registerModel(name:payload:)` / `registerModelPayload(name:data:)`).

## Audio (LoomAudio)

- In Telegram, plugins with the `audio` permission can also play `.wav`, `.caf`, `.m4a` and `.aac` files from their package's `assets/` by file name; the app decodes them in the isolated AudioDecodeXPC service and hands them to LoomAudio (`LoomAudio.soundLoader` / `registerPayload`).
