# Loom in Telegram: language notes

The embedded engine reference (`loomc docs language`, [language.md](../../packages/Loom/Sources/LoomCompiler/Docs/language.md), [shaders.md](../../packages/Loom/Sources/LoomCompiler/Docs/shaders.md), [screens.md](../../packages/Loom/Sources/LoomCompiler/Docs/screens.md), [agents.md](../../packages/Loom/Sources/LoomCompiler/Docs/agents.md)) is generic: it describes the engine and says "the host" where Telegram decides. This page is the Telegram side: which app classes back a Loom view, which app APIs a screen host uses, and the Telegram prelude and libraries. Sections follow language.md. Engine design docs: [github.com/TelegramMessenger/Loom/tree/main/docs](https://github.com/TelegramMessenger/Loom/tree/main/docs).

## Screens, overrides and tools in the app

- Bundled screens are `packages/<Package>/Sources/<Package>/Loom/<id>.loom`, compiled at build time by `LoomScreensPlugin` (the `loom-screens` tool in `packages/LoomTelegram`) or by hand with `tools/loom/compile-screens.sh`, which skips module-only files.
- The Telegram host profile (prelude, libraries, strings) is in `packages/LoomTelegram`; use `loomc-telegram` (`packages/LoomTelegramCLI/Sources/loomc-telegram`) when you need the Telegram prelude and libraries on the command line. `tools/loom/loom docs prelude` and `tools/loom/loom docs libraries` print them (the engine's bare `loomc` has neither); the prelude reference is [prelude.md](../../packages/LoomTelegram/Sources/LoomTelegram/Resources/prelude.md).
- Debug builds read overrides from `~/Library/Application Support/Telegram Loom Screens/<id>.loom` (with `<id>.default.loom` written next to it and `components.loom` compiled with the Telegram prelude). Overrides written through the app's tools are signed; outside Debug the app ignores unsigned files.
- In a Debug app, ⌘⌥L opens the front screen in the Loom editor.
- `loom_strings` searches `Telegram-Mac/en.lproj/Localizable.strings`.
- "Untrusted" documents in Telegram are widgets in messages and plugin content; overrides and agent documents are `user`; bundled screens are `app`. The app compiles no raw Metal from documents, not even from bundled screens (`LoomShaders.allowsDocumentPrograms` is false): a `shader` block draws in the app only when it is Loom shader, the portable subset, which also draws on Linux and Windows. Put a shader that needs full Metal in a `.metal` file of the package and call `LoomShaders.register(bundle: .module)` ([shaders.md](engine/shaders.md)).

## Document modules

- The app's bundled screens are compiled by `tools/loom/compile-screens.sh` (the `loom-screens` tool behind the LoomScreensPlugin build step); module-only files in a package's `Loom/` folder are skipped.
- Shared host modules live in `packages/LoomTelegram/Sources/LoomTelegram/Resources/modules/` and are listed in `LoomTelegramModules.names`; a document imports one with `import dates from "telegram:dates"`. A `<module>.test.loom` beside it runs with `loom test` and calls its functions directly.
- Message entities (bold, links, code, custom emoji, quotes and the rest) become spans in the document: the library hands the raw text and `LoomInputRichText.displayRecords(entities)`, and the document calls `entities.spans(text, list, style)` from `telegram:entities`. Links get palette colours and action ids (`linkPrefix` + offset; `entities.entityAt` and `entities.linkValue` resolve one back); `style` replaces the fields of a kind (`["bold": ["weight": "bold"], "link": ["color": "accent"], "customEmoji": [:]]`) and adds `base` fields to every run. Never build an `NSAttributedString` for a document.
  - A `date` record with Unix seconds in `date` accepts a `formatDate` style or pattern record in `format`. For `"relative"`, supply `style.now` in seconds. A `replacement` label takes precedence. Dates without a format or label keep their source text.
  - A `custom` record with a resolved `value` gets a link. A timecode can carry seconds, including zero. An optional `replacement` changes the display text. `linkValue` returns the original date or custom value.
  - A `pre` record shows a code block with its `language` or the localized copy title. Its header resolves to the original block text. Use `copyCode: false` to disable copying or supply `pre: ["mono": true]` for an inline preview. `inert: true` disables all generated targets.
  - All offsets refer to the original text. Header targets include `pre:` and insertions include the entity type before the offset so a neighbouring link can share that offset. Use `entityAt` to resolve targets.
- Shared Telegram modules live in `packages/LoomTelegram/Sources/LoomTelegram/Resources/modules/` and are imported as `import dates from "telegram:dates"` from any package: `dates` (clock, last-seen and message-list dates; `userStatus`, `userPresence` and `userOnline` read a user's presence facts `status`, `timestamp`, `lastActivity` with the clock and the server time difference) `peerStatus` (the verified/scam/fake/premium/emoji-status mark presentation and its width) and `usernames` (the name in a typed `@name` or a pasted link to a person, for a name field and for a search, and the sentence for a refused name). Use them instead of a Swift formatter. A new module file also needs its name in `LoomTelegramModules.names`. Module functions take no default parameters, and a `.test.loom` reaches them only through the document's own functions.
- File imports stay inside one package's `Loom/` folder. Logic that documents in several packages share (the gift card derivation used by StarsUI and SettingsUI) is a host module: `packages/LoomTelegram/Sources/LoomTelegram/Resources/modules/<name>.loom`, listed in `LoomTelegramModules.names`, imported as `import "telegram:<name>"`. It holds pure `func`s only, names that don't collide with the importing documents' own, and any helper it needs (it can't import a package file).
- A document holds at most 64 `meta` entries. `loom check` passes with more, but the build step fails with "does not decode with the bundled limits … too much meta". Group related constants in one record (`meta row = ["inset": 13, "gap": 2]`) and read the keys from it.

## Libraries and handlers

- `ui`, `store`, `account`, `navigate` and `telegram` are Telegram host libraries (`packages/LoomTelegram/Sources/LoomTelegram/Resources/TelegramLibraries.json`); `loom_docs libraries` lists them with access levels. `ui.pass()` calls `LoomView.passEvent()`.
- `ui.confirm(event, title, text, button, destructive, cancel)` replaces legacy `verifyAlert`; a nil title shows the app name. App example: `Button(l10n("LogoutOptions.LogOut")) { ui.confirm("logoutConfirmed", l10n("Account.Confirm.Logout"), l10n("Account.Confirm.LogoutButton"), true) }` with `on logoutConfirmed() { account.logout() }`.
- Source example from the app: `state canAddAccount = true from account.canAdd()`.
- `store` keeps a document's data in the account database (Postbox) under the namespace the host gives the screen, widget or document.
- `on fieldKey(name, id, send)`: `send` follows the app's send-key setting (Settings > Chat > send with Cmd+Return, legacy `checkSendingAbility`). It replaces InputDataController's `returnKeyInvocation`/`deleteKeyInvocation` with `currentFirstResponderIdentifier` (used by `poll.newtodo`: Backspace in an empty item deletes it, Return on the last item adds one).
- `on paste(id, text)` replaces legacy `window.pastehandler`. `on swipe(direction)` replaces a legacy local `.swipe` event monitor (`wallet.collectible`).
- Meta keys are read by `LoomScreenController`, `LoomScreenModal` and `LoomScreens` in `packages/InputDataUI`:
  - `presentation = "popover"` shows the screen as popover content (`LoomPopovers` in `packages/InputDataUI`).
  - InputDataController equivalents: `alwaysActiveHeader` → `meta headerActive = true`; `updateDoneValue` → `meta doneState`; a legacy list updated with `animated: false` → `meta structuralAnimation = 0`.
  - `returnKey`/`done` and the send key: a Return without the user's send-key modifier (Settings > Chat > send with Cmd+Return) runs neither while any text field has text, as InputDataController does.
  - `barButtons` become `navigationBarActions` drawn by `NavigationBarContent`; `"menu": true` runs the handler on mouse down like a legacy `contextMenu`. The default text style is the stacked-bar title font.
  - `sections` draws the `ui.sections` bar (InputDataUI: `SegmentFitBar` with 32 pt padding) unless the host sets `sectionsBarFactory`. The Swift host passes one child `ViewController` per title in `LoomScreenController.sectionControllers` before the view loads (another Loom screen or a legacy controller); they are shown in a `SectionViewController`. `meta sectionsPaging = "<slot>"` names a Bool slot that allows swiping between those pages (true when absent), so a screen pauses paging in the document while it selects or searches. `meta sectionsPrewarm = "<slot>"` names a list of `["id": shownId, "next": nextId]` records: once the shown page is ready and the app has been idle for 0.75 s, the host loads, mounts and lays out `next` in the background, one step per idle run-loop pass, and stops for good at the first click, key or scroll in the window; a nil `next` prewarms nothing. `onSectionPrewarmed` lets the library warm its own caches for that page.
  - `sensitive = true` also makes `LoomScreenController.currentState` (what the Debug editor opens with) empty.
  - `priority`: a pane that `MajorNavigationController` shows as its empty controller sets the priority of the navigation's Escape, Return, Left and Right handlers; `widget.emptychat` keeps legacy `"medium"`.

## Views

- `Pager` is `SectionViewController`-style paging inside a document (spring m 3, k 1000, c 500, 0.4 s). `LoomScreenController` turns the navigation swipe-back off while `LoomView.pagerBlocksSwipeBack` is true.
- `ScrollView(.horizontal)` and `List(.horizontal)` provide horizontal scrolling and lazy columns; `reveal:` centres a target item and `justify: .center` autoscrolls the selected segment.
- `Image`: no frame sizes to the image; `contentMode` fit/fill/center/stretch maps to `contentGravity` `.resizeAspect`/`.resizeAspectFill`/`.center`/`.resize`; `slice` uses `LoomImageTransform.contentsCenter` (`hardEdges()` matches the layer); `nine` draws nine-part resizable images; `crossfade()` animates content changes; `checkmark(...).selected(...)` scales about the center.
- Telegram prelude: `Switch(on:, enabled:)` wraps `Toggle`; `Checkbox` and `Radio` are `Image(...).checkmark(...)`.
- `Button("title")` is styled like a filled text button.
- `Toggle` is drawn by the engine (glass lens on macOS 26). `offTint`/`disabledTint` replace the off and disabled track colours, with `tint` as the on colour. The admin rights switches use `.offTint("red").disabledTint("secondary@0.6")`. A click moves the switch at once; `.controlled()` (prelude `RowSwitch`/`SwitchRow(controlled: true)`) keeps it where it is until `value` changes, for a host that decides first (passcode, permissions, bot rights); the `onChange` `newValue` is then the requested value.
- `Slider` modes: `lineWidth:` draws a linear progress slider; `vertical: true` draws a vertical slider (e.g. volume popover: `Slider(value: $volume, step: 0.1, vertical: true).padding(h: 6, v: 11).frame(width: 30, height: 100).clip()`); `knob:` customizes the thumb; `.linear([...])` draws segmented progress and seek bars.
- `StepSlider` is drawn by the engine with stepped stops and glass lens motion.
- `Spinner` draws the activity indicator; `RadialProgress` draws circular progress (`iconOffset` = left − right, top − bottom; `animated: false` snaps; `cutout: true` is what outgoing bubbles use); `InfiniteProgress` draws indeterminate progress; `VoiceBlob` draws the voice blob animation.

- `Waveform(peaks, width:, height:, from:, to:, progress:, color:, outside:, played:, bars:)` is a chat family component, not an engine view: one `Path` of rounded bars per colour and a copy clipped to the played width. Pass the size it draws at; `bars` takes `width`, `gap`, `min`, `max`, `radius` and `alignment: "bottom"`.
- `StoryRing(count:, unseen:, size:, …)` is a prelude component, not an engine view: gradient `Rect`s masked by one `mask(path:, stroke:)` arc per story, with replicated loading dashes and an upload arc. The pure prelude func `storyRingModel` lays the arcs out. Pass `size:` equal to the frame it draws in.
- Engine controls for app features: `FireTimer` (auto-delete timer; with `disc:` it draws the invite link row's state disc), `TimePicker`, `ColorPicker`, `CodeField` (login and email codes), `PieChart` (DataUsageUI storage and network usage), `Chart`, `ChartPreview`, `ChartLegend`, `Segments` (filled or `overlapping: true` glass segments), `SearchField` (`LoomSearchView`), `TokenField` (`LoomTokenizedView`).
- `StoryRing`: the story viewer's open animation starts from the avatar, never the ring: hand `StoryInitialIndex.takeControl` the avatar element through `LoomView.interactionView(id:)` (a Loom `Image`) or the native avatar view.
- `FireTimer`: `sparksWhilePaused: true` keeps FireTimer spark timing, motion and fade while paused.
- `CodeField`: `ui.shake(id, true)` shakes the field on an invalid code.
- `Segments`: in the app the capsule is the hosted LoomNative `LiquidGlassView` and the press lens is the engine's `LoomSegmentsLens`; the pill slides on a 0.4 s spring.
- `TextField`: in the app `.textField` maps to InputDataUI's `LoomInputControl`, a `LoomPlainInputField` on the Swift text editor (or a secure field). `.allow` = legacy `allowsReplacementText`; `.rich(...)` uses the app's `InputEditingSession` (the native editor mounted in a Loom surface) with `InputTextDataRowItem`'s metrics, and the prelude's `RichInputRow` wraps it. `.prefix(...)` = `InputDataRowData(defaultText:)`, written `InputRow(…, prefix:)` in the prelude (for example `"t.me/"`); `.suffix(...)` = `InputRow(…, suffix:)`, the Create Bot username ending (`"bot"`). Both work only in the app field.
- `SearchField`: `.tint(color)` = legacy `pickerSearchTheme(black: true)`; `onFocus` = legacy `SearchInteractions`; `.loading` = `isLoading`. The prelude's `SearchRow` wraps it.
- `Media` names in Telegram (the media factory is `LoomScreenController.media`, set on `LoomView.media`; players are the app's own views, same pixels, playback and pausing as legacy):
  - `lottie:<LocalAnimatedSticker>` loops; `lottie:<name>:once` plays once and stops on the last frame, tinted with the element's `.color(...)` when set; `lottie:<name>:tint` loops with the whole animation tinted by `.color(...)` (legacy `LottieColor(keyPath: "")`); `lottie:<name>:still` shows the first frame (`.framesCount(1)`), and `lottie:<name>:still:tint` draws that first frame synchronously, tinted by `.color(...)`, with the sticker not paused by the window (the live reaction amount star: `Media("lottie:star_currency_new:still:tint").color(.white)`). Example: `Media("lottie:business_hours").frame(width: 120, height: 120)`.
  - `emoji:<custom emoji file id>`.
  - `sticker:<fileId>`: an account sticker the screen's library handed over; `LoomStickerFiles.register(file)` (InputDataUI, `LoomScreenController.stickerFiles`) returns the name, and `ui.popover(anchor, "sticker", event)` replies with one. Drawn by legacy's `StickerMediaContentView`, fitted to the box and playing while visible in the key window. `:still` shows its first frame, `:play` plays regardless (a tile does `Media("\(s):\(playing ? "play" : "still")")` with `.onHover { playing = hovering }`), `:inline` is `InlineStickerItemLayer`, as a row's 25 pt sticker value. An unknown id leaves the box empty.
  - The prelude's `Card` is a rounded clipping container that masks `Media` at its corners.
- `.onMove` reorders vertical or horizontal lists; `.moveDisabled(cond)` pins items in place (Username, Edit Bot Username, profile gift collections' All and Add chips); `.onMove(hold: true)` requires a long press before dragging tabs.
- Reorderable rows: put the prelude's `RowSeparator()` after the row (`if i < count(list) - 1`), as legacy rows own their bottom border.
- `.sticky(cond)` = legacy `TableView` stick class (`TableStickItem`); `.sticky("fixed")` = `isFixed`.
- `.elastic`: the chat list's archive reveal and pull-to-refresh read the stretched offset unchanged.
- `.reveal(...)` = legacy `RevealOptionsController` (chat list, news rows) with `RevealMotion`; `style: "pills"` is the news rows' style; `fill: true` is the archive action.

## Properties and modifiers

- `.muted` is the app's `listGrayText` (#6d6d71 in the day theme), darker than `.secondary`.
- `"red.darker"` / `"accent.lighter"` are `NSColor.darker()` / `lighter()` of the token (HSB brightness ×0.85 / ×1.15).
- Palette names are not all token names: the app's tokens (`ColorPalette.documentColors` in `packages/ColorPalette/Sources/ColorPalette/DocumentColors.swift`) map `redUI` to `red`, `greenUI` to `green`, `grayText` to `secondary` and `accentIcon` to `accentIcon`; the `peerAvatar*` palette colours are not tokens. An unknown token draws nothing and `theme.components` returns nil for it, with no error. The CLI's theme has no `accentIcon` or `grayIcon`, so `loom shot` leaves them blank.
- `ceilShares()` divides available height as `ceil((height - insets) / n)` per card (as `DraggingView` drop cards).
- `pixelCenter()` matches `floorToScreenPixels` centring; `pixelCenter("round")` matches `round((H - h) / 2)`.
- Use `cornerRadius(r, curve: "continuous")` for the continuous corner curve.
- Count badges use `cornerRadius(height / 2, curve: "drawn")` (also matches clipped `CGContext.round` paths and segment selectors during size animations).
- `cornerRadius(n, curve: "path")` matches `CGPath(roundedRect:)` and per-corner mask arcs.
- `shadow(..., path: false)` draws a layer shadow without a `shadowPath` (glows).
- `gradient(start: [0, 1], end: [1, 0])` runs bottom-left to top-right, like the premium gradient.
- `gradient(type: "wallpaper", phase:)` draws the morphing chat wallpaper gradient; the app steps `phase` down by one per event and keeps it in `AnimatedGradientBackgroundView.sharedPhase`. Two colours draw a linear gradient; `pattern:` adds a pattern image; `canvas: "screen"` sizes the wallpaper to the screen inside a preview card.
- The Telegram prelude's `Wallpaper()` is `gradient(type: "wallpaper")` without `colors`: it draws the theme's chat background.
- `gradient(space:, samples: 8)` reproduces `PeerInfoCardAppearance.updateCard`: 8 samples of the profile backdrop across each card, the host table calling `setGradientSpaceOffset` on scroll.
- `gradient(type: "shimmer")` draws a phase-locked shimmer (`beginTime = 1`; third colour `"clear"` omits the background; `static: true` freezes it; `within:`/`at:` aligns across siblings; `outside:` cuts out the shape from a foreground fill). The Telegram prelude wraps it as `ShimmerBlock(radius: 4, background:, color:, shine:, fill:, band:, vertical:, within:, at:)` and `Glare(radius: 0, curve:, color: "#ffffff@0.3")`.
- `blur(radius)` uses the same filter as LoomNative `ee2_makeBlurFilter`.
- `blend("plusL")` is a legacy layer's `compositingFilter = "plusL"`, the same Core Animation operation (the wallet card bevel).
- `pixelSnap(false)` keeps a legacy view's unrounded frame and centring, for example a width of 82.796 pt that Loom would otherwise snap to 83 pt.
- `sampling("nearest")` and `sampling("trilinear")` are a legacy layer's `magnificationFilter` and `minificationFilter`; on `Media` they apply to the hosted layer.
- Loom never tints a hosted layer. One that needs an ink (a custom emoji that follows the text colour, a Lottie fill) reads `theme.color(element.style.tint, default:)` from the `LoomTheme` its `update` receives, and the document picks the key with `Media(name).tint(key)` inside a contract. Reading the global `theme.colors` there skips the skin's palette; keep the colour in the layer's re-create key so a palette switch redraws it.
- `mask("shimmer")` is the "thinking" text shimmer: a gradient mask that sweeps over the text in 1.6 s. `mask("pending")` is WalletUI `WalletPendingAmountShimmerView`.
- `mask("row")` / `mask("thumb")`: the Telegram prelude `Row` carries `mask("row")` and `RowIcon` is the `mask("thumb")` icon, so a coloured row thumb dithers consistently in a non-sRGB window (app windows default to sRGB, where nothing is dithered).

- `backdrop(material: "window")` (and `hudWindow`, `titlebar`) draws a within-window visual effect material with a black 0.2 tint layer; the chat topic separator pill uses `hudWindow`/`titlebar` in dark and light themes. `material: "light"` is SettingsUI `DockIconRowItem`'s panel; `ultraDark` is InlineMediaGrid's sensitive and paid pills; `dark` is the 1:1 call's backdrop under the full-window video.
- `backdrop(material: "variableBlur", fade:, edgeSize:)` draws a variable-blur edge fade; `fade: "bottom"` fades a top bar.
- In Telegram, `LoomUIContext.makeGlass` returns LoomNative `LiquidGlassView`, so `.glass` is that native view. Its modes: liquid glass, the blur fallback when the app's `System.liquidGlass` setting is off, a solid fill when blur is off too. The default tint is the palette background (`listBackground` for `appearance: "chrome"`'s lightness test). `appearance: "chrome"` is the modal chrome look (`modal.chrome.loom` header buttons and glass cancel, tinted with darkPalette/whitePalette).
- `glass(interactive: true)` enables `GlassTouchEffect` press spring and stretch; a blending group forwards the press to siblings. `ancestorPress: true` springs the whole button.
- A glass view never clips (`masksToBounds = false`). `glass(clip: true)` masks its `LiquidGlassView` to bounds (for example the main window's update capsule).
- `glass(look: "baked")` is used by the gift cards, price pills, badges and ribbons.
- In Telegram, `LoomUIContext.makeGlassGroup` is LoomNative `GlassContainerView` (`NSGlassEffectContainerView` with liquid glass). The prelude's `GiftRow` uses `glassGroup(spacing: 0)`.
- Blending `glassGroup(spacing: 5)` stacks members in document order, while legacy glass containers use add order: order overlapping members accordingly. The chat header adds right, center and back in that order; the chat input adds the bot menu after voice. `glass(fadesOut: true)` merges glass on removal (the header's panel glass).
- The field-merge composition (component lab) uses the 0.5 s chat-input Bézier (0.35, 1.35, 0.5, 1) on the text and voice ghosts in merging mode.
- The shipping chat header is the `ChatHeader` component of the `chat.screen` scene (element `screen.header`): the back, title pill, right cluster, panel stack and inline pinned bubble are members of one blending group (spacing 5, added cluster, pill, back, panels, pinned) whose content is the part components imported from the `chat.header.part.*.loom` modules, the same components each standalone `chat.header.<part>` screen wraps. The bar bubbles are `interactive` glass; the host presses the panel and inline pinned glass through `LoomView.pressGlass(id:transform:motion:)` so child controls keep their own press feedback.
- The chat scene claims header clicks only inside the hit regions the header reports (bar bubbles, panel stack, inline pinned, selection bar); anything else falls through to the history. A new tappable part of the header returns its frame from a handler (`headerSelection` emits `headerResult` with a `region`) and the host adds it to `ChatHeaderDocumentRegions`, or its taps never arrive.
- `particles(style: "spoiler")` draws the spoiler dust particle emitter with attractors. It plays while `WindowKeyObserver.isKey`. The prelude's `MediaSpoiler` wraps it.
- Font mapping: `font(size: 20, weight: .bold, design: .rounded)` is `.avatar(20)`, `weight: .regular` with `design: .rounded` is `.roundTimer`, `monospaced().fontDesign(.rounded)` is `.digitalRound`, and `monospaced("digits")` is `NSFont.digits`.
- Without `lineHeight`, text keeps native line metrics: the `Text` box height is the height of `TelegramTextLayout.size.height`, so don't add `padding(bottom: 1/2/3)`.
- `selectable()` behaves like a native selectable label (`ChatRowLabelView` with `selectsText`); `selectable("all")` selects the whole value, as legacy value rows did.
- `smoothFonts()` turns on font smoothing, as in `AppMenuRowView`. A legacy row built on `NSTextField` labels is `Text(t).smoothFonts().textAlign(.center)` in the label's frame (forum.settings display modes: 0 px difference).
- `strikeStyle("legacy")` draws the strikethrough like native chat text: 1 pt, centred on the cap height.
- `lineBreak(.middle)` is `TelegramTextLayout` with `truncation: .middle` (channel and file names); `lineBreak(.balance)` is WalletUI's `walletMeasureBalanced`.
- `markdown()` follows legacy markdown descriptions; `markdown(["link": "medium"])` is `MarkdownAttributes(link:)` with a `.medium` font ("[Telegram Premium]()" in the story viewers' empty state); `markdown("links")` is `.markdown` with `detectBold: false`. `markdown()` on `Text(spans:)` matches `parseMarkdownIntoAttributedString`.
- Custom emoji take the slots of `TelegramTextLayout.embeddedItems`. The app's image source answers `lottie:<LocalAnimatedSticker>` (looping, `:once` plays once, `:still` stops on its first frame as `.framesCount(1)`) with `InlineStickerItemLayer` tinted with the text colour, so `Span("🤡").emoji("lottie:ton_logo")` is `.embeddedAnimated(LocalAnimatedSticker.ton_logo.file, color:)` (the clown gives the legacy slot). It never plays in Telegram's lite mode.
- Inline images are TGUIKit `TextInputAttributes.embedded` items with an image.
- Theme images by key: the app's image source answers `theme:<asset>` with the image untinted, `theme:<asset>:<colour token>` with it tinted in that token's palette colour (`Image("theme:Icon_FilterArchive:secondary")`, the same bitmap `precomposed(theme.colors.grayText)` made in Swift) and `theme:<asset>:<token>:<alpha>` with that colour at an alpha from 0 to 1 (`theme:Icon_ForumTabs:grayIcon:0.8`). A fixed colour is `#RRGGBB` or `#RRGGBBAA` in place of the token (`theme:Icon_PremiumBoarding_HighQuality:#9A64EE`, `theme:Icon_EditVideoFlip:#2ea6ff`). `<asset>` is a `TelegramThemeImage` raw value, a vector icon name (`Icon_EditImageUndo`) or any other asset-catalog name; use `white` and `black` for fixed colours. Use it instead of an `icon.*` entry in the app's image table that only tints an image. Keys a mapped colour can't express (a derived accent, `revealAction_accent_foreground`) stay in the table.
- Inline icons in text: a span `emoji` name goes to the screen library's image source as `emoji:<name>` and is sized like a custom emoji in the line, so a `theme:` key there draws nothing. A span `image` takes a theme key and draws it at its natural width. Moving an icon from `emoji` to `image` changes its spacing, so check it in a shot.
- Spoilers in text are `TextInputAttributes.spoiler` ranges covered by the dust emitter.
- `roll(...)` is the wallet transaction intro, where every digit rolls up from zero (the `text` topic); `counter()` is the `WalletDigitRoll` morph on the wallet curve `(0.3, 0, 0.2, 1)`. For a static icon + counter value use `HStack(spacing: 4) { Image(icon) Text(value).padding(top: 1) }`.
- Span `rounded()` is legacy `withDesign(.rounded)`; span `block: true` backgrounds have the shape of LoomNative `TextBlockBackground`; span `quote` lays out as `TelegramTextLayout` lays out `TextInputAttributes.quote`, with the bar drawn as `drawBlockQuoteLine`.
- `placeholderLines(n)` is legacy `InputTextDataRowItem(fitPlaceholderHeight: true)`.

**Transforms and motion (Telegram host notes).**
- The chat history passes its row-update curve to row documents in the state slot `upd`; shared row components take it as a parameter (`.animation(m)`) so rows move with their bubble on animated updates.
- Motion notes: `scale(x:)` with `anchor(.leading)` scales around `(0, 0.5)`; `animation` with `appear: "pixelSteps"` steps incoming dots; container `contentTransition` defaults to 0.18 s easeOut; `contentTransition("flip")` flips cards (add `hardEdges()` for sharp borders); the prelude `Slideshow` component wraps a `contentTransition` container in a clipped parent.
- `transition` mappings: `.bounce` is `animateAlpha(0→1, 0.2)` plus `animateScaleSpring(from: 0.1)` (selection circles, photo badges); `"bounce@0.5"` is the chat toaster's `animateScaleSpring(from: 0.5, duration: 0.3)`; `.slideLeading` is the delete button of an editing peer row; `grow` is `animateScaleCenter` + `animateAlpha`; `springGrow` is `animateScaleSpring`; `softGrow`/`softShrink` are `animateScaleSpring(..., bounce: false)` with `animateAlpha` (the prelude `ColorStrip` swatches and selection ring); `softGrowHold` is legacy `removeOnCompletion: false`; `"fade|shrink@0.01+x20"` is the chat selection check drifting right as it leaves (`animatePosition` +20). Header icon morph: `.transition("grow|shrink").animation(duration: 0.2, curve: "easeInOut")`; pending-request avatars: `springGrow|springShrink` with 0.4 s.
- `LoomNativeMotionControl` is how the 1:1 call's videos run `updateLayout(size:transition:)` on Loom moves; `LoomHostFramedControl` keeps a profile head's own collapse/expand frame code.
- A view whose `.id` changes in place (`Text(t).id("x." + t)`) stays the same view: its appear transition and its `keyframes` don't play again and no exit runs. To pop a replacement in while the old one leaves (legacy remove-then-add with `performSubviewRemoval`), key it: `for f in slice(items, 0, 1) key f.id { ... }` (avatar.constructor's preview foreground).
- Keyframe mappings: the indeterminate arc example is the legacy indeterminate progress arc; `keyframes(gradientColors:, duration: 9, repeat: true)` is the legacy aurora colour flow.
- `onSwipe`, `onHover` and `onDoubleTap` handle horizontal wheel swipes, hover transitions and double clicks.
- `onScrub` phases: `"start"`, `"move"`, `"end"`, `"hover"`.
- `LoomView.dragThreshold = 0` is set for the 1:1 call PIP (`call.peer`), so a 1 pt press-move-release re-snaps instead of swapping, as legacy views that move from the first `mouseDragged`.
- `zIndex` lifted-row example is the wallet's pending-transfer row.
- `aboveNativesInScrolls`: Telegram hosts opt in through `LoomScreens.make(..., aboveNativesInScrolls: true)`, which sets `LoomScreenController.aboveNativesInScrolls` and then the `LoomView` (embedded pages such as `LoomEmbeddedScreen`). The chat history sets `LoomView.liftsContentOverMedia` and `LoomView.mediaFollowsScroll`; a screen document turns both on with `meta liftsContentOverMedia = true` (the shared media and storage grids draw their selection circle over the hosted video cell this way). `LoomView.passesThroughUnpainted` lets a row-wide document sit over a legacy avatar without taking its clicks or context menu.
- `hitThrough()` is legacy `isEventLess`: use it for an edge fade or other decoration drawn over a native table, so clicks reach the table.
- Drop targets: `dropKinds` registers dragged types (replacing `DraggingView.registerForDraggedTypes`), `onDrop` handles the drop; the chat hides its input while `hovering`.

**State and behaviour (Telegram host notes).**
- `hardEdges()`: use it where a view slides or scales to fractional positions.
- `cube(...)` is the story viewer's cube (`StoryListView` `initAnimateTranslate`/`translate(progress:)`).
- `preventsCapture()` matches `TransformImageView.preventsCapture` for protected chats, stories and gallery media.
- `pressScale(1.03)` scales up on click, `pressScale(0.97)` scales down on click; the pressed layer has no edge antialiasing.
- Interaction modifiers: `hoverColor`, `hoverImage`/`pressImage`, `hoverTint`/`pressTint`, `cursor`, `pressOpacity(1)` (no highlight), `onLongPress`, disabled `Button`, `tapOnPress()`, accessibility role `"sensitive"`.
- `onLongPress { ui.menu(…) }`: `ui.menu` comes from the Telegram `ui` library.
- Text menu: in Telegram, `LoomUIContext.textMenu` shows "Copy Selected Text", "Copy Link" over a link, and Translate, as on a native label (`ChatRowLabelView`); `LoomUIContext.copyText` writes RTF, in-app and string pasteboard types, as legacy.
- VoiceOver for tappable rows follows the semantics of the legacy rows (label/value/help, check box or radio for toggles, header prefix for duplicate labels).
- Telegram VoiceOver l10n keys for custom actions: `VoiceOver.Common.Previous`, `VoiceOver.Common.Next`, `VoiceOver.Common.SetPrice`.

## Expressions

- `formatDate`, `formatNumber` and the other `format*` functions use the system locale, while Swift formatters on `appAppearance.locale` use the Telegram language. When a date moves from a library into a document, pass the language: `state appLocale = ["language": "en"] from app.locale()` (`import app`), then `formatDate(ts, "long", appLocale.language)`.
- `utf16(s)` (`length`) counts UTF-16 units, the same way Telegram's server limits (captions, bios, names) count text; use it rather than `count` for those limits.
- `l10n` with arguments goes through `Localization.translate`, the same path as the generated `L` accessors, so a `…_other` key with a count picks `_zero/_one/_few/_many` by the current language: `l10n("AIAssistant.SafetyController.Folders_other", 1)` gives "1 Folder". Keys come from `Telegram-Mac/en.lproj/Localizable.strings`.
- Only records spread: `[...a, ...b]` with two lists builds an empty record, which `join` turns into `""` without an error. Concatenate lists with `a + b`.
- Measure text in the style it is drawn in. `text.measure(t, ["style": "body", "weight": "medium"])` resolves the style through the view's theme exactly as `.font(.body)` draws it (a skin's chat `fontSize`, its `fontFamily`, a registered host style such as `chatInputStateAction`) and measures again when the theme's fonts change; a bare size (`13`, `["size": 13]`) measures the app's text face at that size and only matches text drawn with `.fontSize(13)`. A style needs a runtime with a theme, such as a view's runtime; a viewless planner runtime (`ChatInputRootPlanner`'s standalone one) ignores `style` and measures the bare size.
- Porting a Swift width or height to the document: `text.measure` is `TextSystem.shapeAttributedText` (width rounded up without trailing spaces, one line `floor(ascent + descent) + floor(12 %)` high) and `text.size` is its unrounded width, but `NSAttributedString.size()` keeps trailing spaces and its height is TextKit's `ceil(ascender) + ceil(-descender)` from `text.font`, one point taller for 11 pt. Check which one the old code used with a few strings before moving it, and avoid `text.clusters` on a hot path (it isn't cached; two `text.size` calls are).
- `mask(image:)` and `TemplateIcon` resolve only theme images, not the names a screen's `LoomImageSource` serves; a host image name fills the whole box with the ink. Tint an SF symbol with `Image(name).symbol(size: 12, weight: .medium).color(ink)`.

## Actions

- `emit("event", args…)` reaches the Swift host through `LoomView.onEmit` and, for screens hosted by InputDataUI, `LoomScreenController.onEvent`.
- Telegram prelude rows emit `open`, `toggle`, `disabled` and `menu` with their id; `Header` and `Footer` emit `link` with the clicked target.

## Rules for app screens

- Prefer Telegram prelude components so screens match the rest of the app; the host rejects an override that drops a `state` slot of the bundled screen.

## Moving logic from Swift with fixtures

When a formatter, a sort or a status text moves from a Loom library or host into the document, prove that the document computes what the old Swift computed, case by case. A `.test.loom` `expect` can call the document's pure functions (the `testing` topic, Calling document functions).

An `expect` cannot call a function of an imported module: `rowFields.timerFontSize(…)` is checked as a library function and rejected. A module-only file also cannot have its own `.test.loom` (`loom test` fails with "no views"). Put a function you want to test in the screen document that uses it, or wrap the module function in a one-line document function and test the wrapper.

Row heights a library computed for its host can move too. Map the rows in the document (`map(rows, row => [...row, "height": rowHeight(row)])`), keep the mapped list in state, and let the host's height hint or placement read `row["height"]` from that state (`runtime.value(of:)`) instead of a Swift array (`chat.inputcontext`). On a hot path, derive a row value once per component (`let mark = …`) and pass it on: every extra function call and `let` costs about 0.3 µs a row in `loom profile`.

1. **Print the old results.** In a throwaway XCTest on the base commit (a scratch package that depends on the Swift package by path is enough for a light package such as `Strings`), call the old function on many inputs: boundaries, ± 1 around them, and a few thousand seeded random values. Write one JSON line per case to a file; `print` from a test interleaves with XCTest's own output and cuts lines.

   ```swift
   var lines: [String] = []
   for value in values {
       let record: [String: Any] = ["fn": "shortCount", "args": [value], "result": value.prettyNumber, "name": "shortCount(\(value))"]
       lines.append(String(decoding: try JSONSerialization.data(withJSONObject: record, options: [.sortedKeys]), as: UTF8.self))
   }
   try (lines.joined(separator: "\n") + "\n").write(toFile: ProcessInfo.processInfo.environment["FIXTURES_OUT"] ?? "/tmp/fixtures.jsonl", atomically: true, encoding: .utf8)
   ```
   Map what Loom does not have to plain values first: an optional to `NSNull()`, an enum to its name, a record to a dictionary with the fields the document reads.
2. **Convert and run.** `tools/loom/fixtures-to-test /tmp/fixtures.jsonl --out <Loom folder>/<id>.test.loom --check <id>` writes one `expect(fn(args) == result)` per case, 50 to a test named `<fn> fixtures N`, replaces the blocks of an earlier run and keeps every other test, runs `loom test`, and lists failing cases by name with the value the document returned. A test stops at its first failing case; `--per-test 1` shows every one.
   - Literals are exact: strings are escaped (also `\(`), and a string the lexer would merge with its quote (a leading combining mark, control characters) becomes `jsonParse("…")`; integers stay integers (beyond ±9·10¹⁵ as `(a * 1000000000 + b)`), doubles keep a decimal point and round-trip, `nil`, lists and records (`[:]`).
   - `--tolerance 1e-9` compares a double result as `abs(fn(args) - result) <= 1e-9`. Inside lists and records `3` and `3.0` differ, so make the Swift side emit the type the document returns.
   - Text that depends on the locale (decimal separator, plural forms) comes out in the XCTest's locale; normalise it in the XCTest or feed the document the same locale.
3. **Commit the move and the generated tests together**, and delete the throwaway package. Fixture tests are cheap: 2,195 cases of `shortCount` in 44 tests run in about 20 s, most of it the CLI's start.
4. **Sizes and colours the app resolves stay unknown in `loom test` and `loom shot`.** `imageSize` returns `nil` there for every `icon.*` and `theme:` name, and only the 28 keys in `tools/loom/theme/themes.json` resolve (the rest: skins/architecture.md §11). A test that compares a frame with `imageSize` passes at 0 × 0, so prove a host image size or an app-only colour key in the running app.

Traps when the moved logic picks colours or text:
- Hand a colour as sRGB components (`LoomColorComponents.rgbaList`) and derive hex, lightness and tints in the document. AppKit's deviceRGB to sRGB conversion is the identity, so `0.2126r + 0.7152g + 0.0722b` on those components matches `NSColor.lightness`.
- Host text (`LoomHostText`) bakes its colour when Swift shapes it. When the document picks the ink, shape one layout per ink under its own host name (`back.black`, `back.white`) and let the document choose the host.
- `loom shot` and the skin goldens use `tools/loom/theme/themes.json`, which holds only the Loom base colour keys. App keys such as `darkGrayText` or `muted` draw the fallback ink there, so a golden moves when a document switches a literal hex to such a key, while the app draws the same palette colour.
- A flow test whose document imports a sibling module (`import "./webapp.peer.loom"`) compiles with `modules: LoomScreenBuild.moduleFiles(root: <Loom folder>)`; without it the compile fails with "module imports require a resolver".

When a library stops reading a string and the document passes it as an argument (`lib.fn(l10n("Key"))`), check that argument in the test with its English text: `l10n` written in the test itself returns the key, while the document's call is resolved, so `expectCall("lib.fn", args: [l10n("Key")])` fails and `args: ["English text"]` passes. Swift flow tests in LoomTelegram get the key in both places.

## Physics (Loom2D)

- In Telegram, "untrusted documents" in the physics limits are message widgets (200 bodies, 30 fps, 4 ms frame budget).

## 3D scenes (Loom3D)

- In Telegram, untrusted 3D model files (glTF, USDZ, OBJ from plugins or messages) are parsed only inside the sandboxed `ModelPreviewService` XPC (packages/ModelPreviewUI, `ModelPreviewRemote`); the app hands the validated payload to Loom3D (`Loom3D.registerModel(name:payload:)` / `registerModelPayload(name:data:)`).

## Audio (LoomAudio)

- In Telegram, plugins with the `audio` permission can also play `.wav`, `.caf`, `.m4a` and `.aac` files from their package's `assets/` by file name; the app decodes them in the isolated AudioDecodeXPC service and hands them to LoomAudio (`LoomAudio.soundLoader` / `registerPayload`).
