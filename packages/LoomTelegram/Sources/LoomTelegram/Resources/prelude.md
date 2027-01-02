# Telegram prelude

`LoomPrelude.telegram` (`packages/LoomTelegram/Sources/LoomTelegram/Resources/prelude.loom` with `families/*.loom`, loaded by `LoomPrelude` in `Prelude.swift`) is compiled together with every app screen. The components keep the metrics of the legacy rows they replaced (proven pixel for pixel when they were built), so new screens match the rest of the app. The second column describes each component's behaviour and names the legacy row it replaced, which helps when reading old code.

## Where components live

The prelude is split by contract family, and names stay global: screens and skins call every component by name, with no import. `prelude.loom` is the core: the design constants, the types, the shared components (pages, rows, sections, buttons, fields) and the contracts of the core families (`primitive`, `control`, `list`, `data`, `identity`, `feedback`, `navigation`, `modal`). Every other family in [contracts.json](contracts.json) has one module, `families/<family>.loom` (`location` is in `media`, `wallpaper` in `settings`), with the helpers and constants only that family uses. The compiler parses the core and only the families a document names, so `loom check`, the build plugin, live reload and skin recompiles skip the rest, and a family edit recompiles only the screens that use it.

Add a contract to its family's file and list it in `contracts.json`. Run `python3 -B tools/loom/split-prelude.py` after adding a contract, a family or a helper: it moves every declaration to its module (a contract that a core component calls stays in the core) and writes the same files when nothing moved; `--check` reports a misplaced declaration.

## Design constants

The prelude declares the layout values that screens share. Every screen sees them without an import, and they compile to the same bytecode as the literal, so changing one in `prelude.loom` restyles every screen that uses it (live in a Debug build, as a Loom update in a beta).

| Constant | Value | Use |
|---|---|---|
| `pageInset` | 20 | Side inset of the page, cards, modal content and centred text: `.padding(h: pageInset)`; the trailing inset of headers and footers |
| `rowInset` | 14 | Horizontal padding inside a row: `.padding(h: rowInset)`, the `RowSeparator` insets |
| `headerInset` | 34 | Where header and footer text starts, aligned with the row text inside a card: `.padding(leading: headerInset, …)` |
| `sectionGap` | 20 | The gap `SectionGap()` leaves between sections |
| `listRowHeight` | 40 | Height of a standard row: `Row`'s default, `.padding(h: rowInset).frame(height: listRowHeight)` |
| `cardCornerRadius` | 20 | Corner radius of a card: `.background(.card).cornerRadius(cardCornerRadius)` |

Use the constant whenever a value plays one of these roles; keep a literal for anything else that only happens to have the same number (a 40 pt avatar, a capsule button of height 40 with radius 20). A screen's own name wins over a prelude constant with the same name.

A user `components.loom` can override them: `let pageInset = 24` there wins over the prelude's value, and every screen that isn't locked or sensitive recompiles with it in the background ([user prelude](../../../../../docs/loom/screens/files-and-overrides.md#user-prelude)). Dictator and tools paired through Loom Developer do this with `loom_write_components`: it applies at once, and `loom_undo` with the id `components` steps back. It is the preferred way to change spacing everywhere.

## Role primitives

Use these contracts for individual elements inside a composition. Keep the localised text, image name, accessibility labels, layout and events in the caller. Each skin maps the roles to its own typography, colours and shapes. The `allowedValues` lists in [contracts.json](contracts.json) give the visual choices for each parameter. The separate `roles` lists specify VoiceOver requirements. Built-in and Desktop use the default appearance for unknown choices.

| Component | Behaviour |
|---|---|
| `Label(text:role:tone:)` | Body text by default (`.primary`). Use `.secondary` for descriptions, `.caption` inside a card, `.footnote` on a page, `.row` and `.rowValue` for list text, `.title` for bar titles, `.accent` for links, `.destructive` for destructive text and `.badge` for badge digits. Other sizes follow the theme's type scale: `.small` and `.smallStrong` (footnote), `.callout` and `.calloutStrong`, `.headline`, `.heading` (title), `.largeTitle` and `.display` (a hero number). `tone` replaces the role's ink with `.primary`, `.secondary`, `.muted` (page captions), `.accent`, `.destructive`, `.onAccent` (text on an accent fill) or `.onColor` (text on a gradient or picture). |
| `Icon(name:role:size:)` | `.original` preserves a theme image's colours. Template roles are `.primary` for chrome, `.secondary`, `.accent`, `.destructive` and `.onAccent`. Omit size for intrinsic dimensions or give the side of a square in points. Label the enclosing control for VoiceOver. |
| `Surface(role:shape:) { }` | Stacks optional content on `.card` (default), `.page`, `.highlight`, `.selection`, `.accent`, `.outline` or `.badge`. Choose `.rectangle` (default), `.card`, `.tile` or `.capsule`. Give an empty surface a frame. |
| `Separator(role:)` | A divider across the stack with `.standard` (default), `.subtle` or `.strong` contrast. Apply the caller's insets with padding. |
| `Avatar(image:size:shape:)` | A peer or chat picture in a `size` point square. `.image` (default) draws it as the image provider renders it; `.circle` clips it. A peer without a photo shows its letters in the screen's default avatar font; `peer:<id>:letters:<pt>` asks for `<pt>` point letters instead, 1 to 200. Label the enclosing control for VoiceOver. |
| `StackedAvatar(image:size:cut:clipped:)` | A picture of an overlapping stack, cut on its leading side by a circle `size + cut` wide whose centre sits `cut - size` points from the picture's centre, so the picture before it reads as lying on top. `clipped: false` draws it whole. `AvatarStack(images:size:step:cut:)` cuts every picture after the first. |
| `TitleBadge(text:kind:selected:)` | A decorative tag such as NEW (`.new`); `selected` inverts it on a selected list row. The row carries its meaning. |
| `Counter(text:kind:)` | A count bubble: `.accent` (default) for unread counts, `.prominent` for pending requests. Give the caller's accessible value. |
| `LinearProgress(value:kind:)` | A determinate 0…1 bar across the offered width; `.subtle` uses the quieter track. |

## List contracts

Format 2 skins declare version 1 for each implemented name below. Keep a single root for caller modifiers. Rows own their IDs, hit targets, enabled state and actions. These contracts apply on ordinary screens. Protected screens keep the built-in list.

| Contract | Caller and behaviour |
|---|---|
| `ListSectionGap()` | `SectionGap()` forwards here so older skins can still supply their bounded spacer. Respect caller height overrides. |
| `ListSectionBand(part:)` | Wrap the first gap, a divider, a break after a visible footer, a footer, or a grouped-settings footer. The default passes the original content through. |
| `ListSectionBreak(gap:first:)` | The page kit's section boundary: a section with a positive gap starts with it. `first` is true when no visible section precedes it. A footer stays a `Footer` above the break, so a skin can draw one band that holds both. |
| `ListCard(trailing:) { }` | `Card` forwards its content. Place it once, in order, inside the clipped card. Keep the final spacer (1 pt by default, 0 for flush content) inside and the page inset outside. |
| `ListSectionHeader(text:selectable:tight:table:)` | `Header` forwards all four parameters. Preserve selectable Markdown and emit `link(url)`. Tight or table layout uses 5 pt below the text. |
| `Footer(text:selectable:bold:tight:)` | Keep links active with `bold: false` and emit `link(url)`. Tight notes omit the bottom padding. |
| `RowSeparator(inset:)` | Add the extra inset at the leading edge only, inside the two row insets. |
| `RowIcon(name:)` | Keep the thumbnail mask, intrinsic size and trailing gap. |
| `ListRowTitle(text:role:enabled:)` | `RowTitle` maps text, secondary, accent and red to primary, secondary, accent and destructive. Disabled titles use secondary ink. |
| `ListRowTitleDesc(title:desc:enabled:detailRole:)` | `RowTitleDesc` maps the description the same way. Keep the title as the VoiceOver label and the description as help. Disabling a row dims only the title. |
| `ListRowFrame(id:height:enabled:) { }` | `Row` forwards its content once. Keep the minimum height, row mask, ID, menu and enabled or disabled tap routing. Legacy `Row` wrappers and the data-driven `ListRow(item:)` keep their names. |
| `RowAccessory(kind:text:on:enabled:pending:)` | `RowValue` uses the text fallback. The next, check, switch, loading, spinner and trailing helpers supply their own content. Forward that slot once without adding a layout container. It carries the mirrored image, radio semantics, native toggle or pending animation. |
| `PeerRow(id:avatar:title:…)` | Preserve the public peer parameters below, the caller's ID, the trust label and the custom accessibility action. Reserve one point of the requested height for the divider. |
| `TextSeparator(text:height:)` | Center the caption and both rules within the requested height. |

Both title roles default to primary for unknown values. Local components named `Card` or `Header` remain independent.

## Control contracts

Format 2 skins can replace these six version 1 components independently. Keep the native control and a single root so the caller can attach its ID, accessibility label and actions. For example, a skin can tint the inactive switch track with `Toggle(value: on).disabled(!enabled).offTint("secondary")`.

| Component | Behaviour |
|---|---|
| `Switch(on:enabled:)` | Keep the toggle value and disabled state. `RowSwitch` supplies controlled mode, the pending indicator and busy state. `PeerRow` uses the same switch. |
| `Checkbox(selected:selectedImage:unselectedImage:role:)` | Keep the caller’s image pair, checkmark transition and accessibility role. The default role is `checkBox`. |
| `Radio(selected:selectedImage:unselectedImage:)` | Use the supplied images with a `radioButton` role. |
| `BoxCheckbox(selected:enabled:)` | Draw the decorative 22 × 22 box. Its parent handles VoiceOver and interaction. |
| `TextButtonFrame(title:enabled:selected:loading:)` | `TextButton` supplies the complete label, optional subtitle, image or progress indicator through the content slot. |
| `IconButtonFrame(image:enabled:selected:)` | `ImageButton` supplies the image with its hover, press and selection states through the content slot. |

Use `TextButton` and `ImageButton` in screens. The wrappers keep the caller's layout, disabled state, cursor and press behaviour. A frame implementation keeps one `Button` and forwards `slot content()` once. Its fallback renders the title or image for standalone previews. Apply decorations such as a selection border to the button without adding a container.

## Chat list contracts

The chat list, the forum sidebar and chat search draw their rows through these contracts. Text roles switch to the selection ink when `active`; `ink` replaces a role's resting ink with a data colour (a secret chat's title, a status colour). `smooth` turns on font smoothing where the host asks for it. Every implementation keeps a single root without a top-level `if` on a dynamic parameter, so the caller's modifiers (line limits, frames, ids, offsets) land on it.

| Component | Behaviour |
|---|---|
| `ChatListText(text:role:active:smooth:ink:)` | One line of chat list text: `.title`, `.date`, `.preview`, `.sender`, `.activity`, topic chips, the search and result roles, `.section` headers and `.storyTitle` under a story avatar. The caller sets the line limit and width. |
| `ChatListRichText(spans:role:active:smooth:ink:)` | The same roles over platform-neutral spans (previews, senders, topic chips). |
| `MeasuredText(spans:smooth:ink:)` | Spans the host measured and styled, in the host's frame. Keep the metrics. |
| `UnreadCount(variant: .row, text:state:smooth:ink:)` | The unread count bubble: `.unread`, `.muted`, `.selected` or `.accent` (pending requests); `ink` replaces the count colour. |
| `UnreadCount(variant: .avatar, text:state:)` | The count on an avatar corner in the compact list, ringed with the page colour. |
| `UnreadCount(variant: .dense, text:state:)` | The count of a dense row; animates its number. |
| `TypingIndicator(kind:color:base:still:)` | The typing (1), uploading (2), recording (3) or sticker (4) mark; `still` draws static typing dots when motion is reduced. |
| `ListHighlight(fill:, variant: .row)`, `ListHighlight(fill:, variant: .tile)` | The selection, hover or menu plate of a row or of a compact avatar tile. |
| `MonoforumTag(text:active:width:height:smooth:)`, `MiniAppPill(text:active:width:height:smooth:glass:)` | Host-measured tags after a title and the Open pill of a mini app bot. |
| `ChatListTag(text:spans:color:fill:selected:smooth:)` | A folder tag in its data colour. |
| `ChatListCard(fill:stroke:clamp:) { }` | The card behind banners, notices and session prompts. |
| `FolderTabBadge(text:fill:ink:width:height:smooth:)` | The unread count on a folder tab, sized by the host's measured badge, in the folder palette's fill and ink. |
| `FolderDropPlate(frame:selected:impact:duration:)`, `FolderDropImage(name:frame:opacity:duration:curve:)`, `FolderDropBand(band:turn:width:height:) { }` | The chat-to-folder drop feedback: the accent plate behind a hovered folder and its landing flash, a host snapshot of a folder part at its magnified frame, and the feathered band that carries the folder highlight between targets. |
| `CalendarDayCell(number:label:value:enabled:selected:inRange:today:preview:)` | A calendar day showing its number, selection, range and an optional photo. The caller supplies the label, disabled state and tap action. |
| `AppIconTile(image:selected:locked:loading:)` | A dock icon with its selection ring, premium lock and download state. The caller positions the tile and handles selection. |
| `AboutVersionInfo(name:version:description:)` | The application name, version and description. Following either version link requests a copy of the version. |
| `LanguageSuggestionLine(title:subtitle:titleHeight:separatorHeight:heading:selected:)` | A bilingual heading or choice in the language suggestion panel, with an optional selection mark and a divider. |
| `AudioTrackCover(artwork:state:)` | The circular audio picker cover with optional artwork and distinct play, paused and playing indicators. The caller handles preview taps. |
| `MediaTileDuration(text:streamable:)` | A video duration badge over a media tile, with separate corners for streaming video. |
| `MediaTileCheck(selected:small:)` | The selection circle over a photo or a video of a media grid, or the small one over the picture of a row. |
| `MediaTileShade(width:height:radius:small:)` | The tint over a selected photo or video of a media grid, or over the picture of a row. |
| `SettingsGiftGlyph(mask:market:sendGiftColor:giftMarketColors:)` | The send gift or marketplace symbol in settings, using the gift palette supplied by the account when available. |
| `NameColorSample(palette:kind:)` | A name colour palette shown as a picker swatch, its selection ring or a compact preview in the profile strip. |
| `TranscriptionGlyph(kind:)` | A speech transcription feature, model status or disclosure glyph. The skin supplies the artwork and tint for each kind. |
| `TranscriptionPreview(levels:sampleWidth:)` | The speech recognition illustration. Draw the waveform and pulsing microphone and scroll the repeated sample supplied by the screen. |
| `SidebarFolderItem(id:icon:spans:selected:badge:unmuted:width:scale:metrics:cutout:)` | A sidebar folder with its icon, attributed title and unread count. The host keeps the accessibility label, actions and reorder behavior. |
| `ArticleDisclosureGlyph(open:color:)` | Disclosure indicator for expandable sections and quotations. |
| `ArticleListMarker(checked:ordered:number:size:design:ink:box:ascender:descender:xHeight:accent:foreground:outline:)` | A checklist, number or bullet aligned to the first line of an article item. |
| `ArticleCodeHeader(language:accent:)` | The language and copy affordance above a code listing. The document owns the clipboard action. |
| `ArticleDivider(available:separator:)` | A centered rule between sections of an article. |
| `ArticleCodeFrame(accent:)` | A code listing container with a tinted surface and an accent bar. |
| `ArticlePullQuote(accent:)` | A highlighted quotation with an opening mark and a caption slot. |
| `ArticleRichParagraph(spans:size:weight:design:lineHeight:ink:align:)` | Typeset attributed text in article paragraphs, quotes, lists and headings. The caller handles links. |
| `ArticleCodeListing(spans:size:ink:box:)` | Monospaced source text with the article line metrics and code insets. |
| `ArticleQuoteSummary(text:size:weight:design:ink:box:rtl:)` | A collapsed quotation that keeps the reading direction and line metrics of the article. |
| `ArticleQuoteFrame(accent:rtl:collapsible:)` | Quotation panel with a leading rule and a mark opposite it when there is no disclosure control. |
| `StoryToolGlyph(name:tint:w:h:)` | A fitted and pixel-centered tool icon for the story editor. |
| `StoryTimerGlyph(period:name:tint:w:h:enabled:)` | Timer artwork and period in the story editor toolbar. |
| `StoryClipStepLabel(title:enabled:)` | Step label for the story clip controls. |
| `StoryCollageGlyph(grid:selected:)` | Collage stencil with a circular selection mark. The document calculates the grid from the chosen layout. |
| `AssistantDisclosure(glyph:open:)` | Animated disclosure for assistant projects and sections. |
| `AssistantRowContent(title:color:glyph:image:liveAvatar:selected:unread:detail:busy:indent:isProject:hideDetail:detailWidth:)` | Icon, title, activity and unread count for an assistant sidebar row. The document owns hover, media playback and actions. |
| `VideoCaptionLine(cue:lineHeight:reduceMotion:)` | A live subtitle with a moving highlight over the current word. The player positions the line above controls and ads. |
| `VideoCaptionDownload(message:undoTitle:width:)` | A live captions download notice with an accessible undo action. |
| `DownloadsCapsule(width:title:status:progress:downloading:scale:duration:)` | The downloads capsule above the list: title and status on one line, a chevron and a progress line while a file downloads. The caller adds the tap and accessibility. |

## Sign-in contracts

Sign-in, passcode and recovery screens are protected: imported skins never reach them, and an official skin restyles them only through contracts marked `protected`. These sign-in pieces are protected. Native text and code fields stay in the screen and arrive as content.

| Component | Behaviour |
|---|---|
| `AuthHeader(title:animation:size:centered:)` | The step's animation (a lottie name, or none) and title. `centered` keeps a wrapping title centered. |
| `AuthButton(title:enabled:loading:)` | The step's primary button. A non-nil `loading` shows a spinner while true. The caller adds the id, taps and busy state. |
| `AuthField(lines:) { }` | The box around one or two native fields, with a rule between two lines. |
| `PhoneInput(country:separator:) { }` | The phone card: the country row emits `country`; the code and number fields arrive as content. |
| `QrLoginCard(image:cycle:revealed:matrix:loading:title:steps:)` | The QR code with its loading matrix, the title and the numbered steps. Keeps the `qr*` and `help` ids. |
| `PasscodeField(verifying:) { }` | The lock screen's passcode capsule: the secure field arrives as content; the unlock button (`submit`) emits `unlock` and spins while verifying. |
| `LockButton(title:icon:)` | A filled lock or recovery button (Touch ID, Try Again) with an optional leading icon. |

`MiniAppHeader(view:)` draws the header of a standalone mini app from the host's header facts (title, measured verification and status marks, back or close, more) in the colours the mini app asked for; it emits `leftAction` and `openMenu`. The web content stays a native slot.

Plugin UI is protected too. `PluginBadge(name:icon:text:update:kind:)` is the provenance badge that marks it: the plugin's icon or initial, an update dot and optional text, in the `.floating`, `.page` or `.bar` placement. The caller adds the id, taps, tooltip and announcement. The rest of plugin chrome is protected the same way: `PluginTile(icon:initial:kind:)` (`.row`, `.result`, `.install`, `.hero`), `PluginTag(text:kind:)`, `PluginFloatingButton(symbol:)`, `PluginBarButton(title:)`, `PluginRiskDot(severe:)`, and the composer's `PluginMonogram(text:size:)`, `PluginSendButton(size:)`, `PluginPrompt(text:size:mono:muted:)` and `PluginComposerField(kind:) { }`, whose text input stays a host slot.

The in-app browser draws through `BrowserFrame { }`, `BrowserTab(tab:title:initial:ink:badge:url:maxTextWidth:maxTitleWidth:)` for the selected tab, `BrowserTabIcon(tab:initial:ink:)` and `BrowserButton(media:overlay:)`. A mini app's page uses `MiniAppButton(button:id:)`, `MiniAppBottomBar(fill:border:) { }`, `MiniAppPlaceholder(kind:sticker:)` and `ProgressMeter(variant: .page, value:kind:)`. `PageFindBar(summary:canMove:rounded:) { }` is the find-in-page bar of the browser and Instant View: the search field arrives as content; it emits `findMove(backwards)` and `closeFind`.

`ProgressRing(size:lineWidth:track:)` is an accent activity ring over its track, and `StepMark(state:)` the done, active or pending mark of a step list. `SymbolIcon(name:ink:size:weight:)` draws a system symbol; `PushButton(title:size:)` is the system push button.

Native text inputs are host slots, never contracts. Core screens place them through `TextInput(text:placeholder:size:mono:fill:)`, `FieldInput(placeholder:size:fill:)` for a host-owned value (`secretField`), `PlainTextInput(text:placeholder:fill:)` and `PlainInput(placeholder:)` for the engine field without styling (a one-line field sits in `TextFieldFrame(focused:error:composer:) { slot input(fill) { PlainTextInput(…, fill: fill) } }`, which picks the fill and draws any underline), `TipAmountInput(text:placeholder:)` for the light right-aligned amount of a checkout tip, `CodeInput(count:)` for a code field `SearchInput(text:placeholder:loading:)`, `BareSearchInput(text:insets:placeholder:loading:)` for the chromeless field a `SearchInputFrame` gets insets for (the frame draws the placeholder, the field takes it as its name for a screen reader), and `FilledSearchInput(text:fill:)` for a search field on a fill; the caller adds ids, limits, secure entry and handlers.

The locked screens draw through protected auth contracts: `AuthButton(title:enabled:loading:variant:)`, `AuthPhotoPicker(photo:)`, `FieldUnderline(error:)`, `ServicePill(visible:) { }`, `HeroGlow(colors:animated:)`, `GlassStatusCard(appearance:) { }`, `AuthUpdateBar(tint:) { }`, `AuthProxyButton(image:connecting:)`, `AuthAccountPill(avatar:)`, `AuthCodeTile(emoji:) { }`, `DatabaseUpgradeBar(width:fraction:)`, `DatabaseUpgradePercent(value:smooth:)`, `RecoveryProgress(value:)`, `InvoicePhoto(image:width:height:)` and `TipChip(title:width:selected:)`. `BusyIndicator(variant: .tinted, ink:)` is a spinner in a data ink.

Editor and input ink layers draw through the editor contracts: `EditorCaret(x:y:width:height:)`, `EditorMarkedUnderline(x:y:width:)`, `EditorMediaSelection(focused:)`, `EditorTableKnob(size:)`, `EditorSpoilerCover(x:y:width:height:)`, `EditorListMarkerText(text:font:)`, `CaptionBlockTitle(text:ink:)` and `QuoteFadeMask()`. Shapes whose geometry and ink the core computes use `InkRect(ink:radius:)`, `InkPath(path:ink:)` and `InkClip(path:width:height:) { }`. Inline sticker placeholders shimmer with `StickerShimmerSweep(colors:area:at:outside:radius:width:height:)`; `StatusEmoji(name:tint:)` is a peer's emoji status. A document that only holds logic uses `Spacer().hidden()` as its root.

The Instant View article (`instantPage.article`) draws through `ArticleBodyText(spans:size:lineHeight:ink:align:design:)`, `ArticleLine(text:size:ink:design:weight:)`, `ArticleListNumber(text:size:ink:design:)`, `ArticleBullet(ink:)`, `ArticleCodeLanguage(title:ink:fill:id:)`, `ArticleDetailsArrow(ink:)`, `ArticlePressButton(press:) { }`, `ArticleMediaImage(image:width:height:radius:)`, `ArticleMediaRing(state:progress:backing:)`, `ArticleAudioToggle(image:)`, `ArticleAudioTitle(spans:)`, `ArticleAudioProgress(progress:clock:fetching:track:ink:)`, `ArticleAudioIdle(track:ink:)`, `ArticleTableCellFrame(fill:width:height:border:borderWidth:rounded:corners:)`, `ArticleTableCorners(width:height:corners:page:border:borderWidth:)`, `ArticleTableCellText(spans:size:lineHeight:ink:align:design:)` and `ArticlePage(fill:) { }`.

The floating AI assistant draws through `AssistantBubbleGlass()`, `AssistantBubbleDisc()`, `AssistantBubbleRing(path:live:)` and `BubbleCount(variant: .count) { }`. Plain engine fields go through `PlainTextInput(text:placeholder:)`. `IconAction(variant: .standard, image:size:enabled:)` and `GlassTextButton(title:ink:tint:size:width:height:radius:appearance:enabled:loading:)` are the shared interactive glass buttons.

## Settings, chat list and profile parts

Settings pages, chat list rows, the empty-chat widgets, the video avatar editor and the profile screens draw these pieces through contracts. The caller keeps ids, taps and accessibility.

| Component | Behaviour |
|---|---|
| `BusyIndicator(variant: .tile, size:)` | A round dimmed busy spinner over a theme, skin or colour tile. |
| `AccentSwatch(color:inner:selected:ring:busy:)` | An accent colour choice: a filled circle, an optional inner gradient, the selection ring and a busy spinner. |
| `CustomColorSwatch()` | The custom colour choice drawn as a ring of colour dots. |
| `SkinThumbnail(look:radius:)` | A miniature chat preview of a skin or theme look: background, header, bubbles. |
| `DockIconPanel(width:height:) { }` | The frosted panel that holds the app icon choices. |
| `StorageUsageBar(width:progress:)` | The thin bar that shows how much of the disk Telegram uses. |
| `UsagePie(items:text:)` | The storage or network usage pie chart with its centre label. |
| `RowTile(name:fill:variant:)` | A row icon drawn white on a coloured rounded tile. |
| `PasswordStrengthSegment(index:level:previous:reduce:)` | One segment of the passcode strength meter, filled and coloured by strength. |
| `PasswordStrengthMeter(level:previous:reduce:titles:)` | The passcode strength meter: three segments and the strength title. |
| `PremiumLimitPointer(text:ratio:colors:)` | The gradient pointer badge that shows the current count above a limit scale. |
| `PremiumLimitScale(freeTitle:free:premiumTitle:premium:colors:)` | The free and premium halves of a limit scale with their values. |
| `PremiumShimmerButton(title:colors:)` | The gradient upgrade button with a moving shine and the double-limit animation. |
| `ChatBadge(variant: .star)` | The star badge on a chat row avatar. |
| `ChatListBirthdayMask()` | The cut-out mask an avatar takes next to the birthday mark. |
| `ChatListDelivery(image:active:)` | The sent or read checks of the last message in a chat row. |
| `ChatBadge(variant: .gram, active:muted:)` | The gram badge of a chat row. |
| `ChatListOnlineDot(active:visible:)` | The online dot on a chat row avatar. |
| `ChatBadge(variant: .assistant, active:muted:mutedInk:)` | The assistant badge of a chat row. |
| `ChatBadge(variant: .mention, active:muted:)`, `.reaction`, `.poll` | The unread mark on the avatar of a narrow chat row. |
| `ChatListTimerBadge(peer:label:size:smooth:)` | The auto-delete timer badge on a chat row avatar. |
| `ContentCard(variant: .widget) { }` | The glass card an empty-chat widget sits on. |
| `WidgetPill(selected:monochrome:bubbled:smooth:) { }` | A pill button or choice in an empty-chat widget. |
| `SymbolGlyph(symbol:ink:size:)` | A system symbol glyph at the widget glyph size. |
| `VideoCropOutline(w:h:left:top:right:bottom:)` | The dimmed round crop outline with corner handles of the video avatar editor. |
| `VideoFilmstrip(w:h:left:right:count:revision:)` | The video thumbnail strip with the trimmed-out parts dimmed. |
| `TrimTimelineFrame(w:) { }` | The shadowed frame that holds the trim timeline. |
| `TrimMarker()` | The playback position marker on a trim timeline. |
| `TrimHandle(width:trailing:)` | A start or end handle of a trim timeline. |
| `PlayheadDot(size:)` | A white dot that marks a chosen moment. |
| `ActionButton(title:variant:)` | Shared action button (`primary`, `emphasized`, `cta`, `action`, `solid`, `filled`, `filledRect`, `glass`, `glassFilled`, `video`, `videoPrimary`, `sheet`, `sheetPrimary`, `dialog`, `inline`, `add`, `panel`, `prominent`, `compact`, `launch`, `info`, `editor`, `pinned`). |
| `TintedDivider(ink:)` | A hairline in a colour that comes from data, such as a profile palette. |
| `ProfileSurface(fill:shape:) { }` | A card or section background in a colour that comes from data, such as a profile palette. |
| `SecretKeyIdenticon(paths:side:)` | The secret chat key image drawn from its three colour layers. |
| `GlassCheckbox(selected:)` | A white round checkbox over glass or a photo. |
| `GlassPill(glass:tint:) { }` | A small glass or tinted pill that holds a control and its title. |
| `IconAction(variant: .sheet, image:size:)` | A round glass icon button over a preview. |
| `ActionButton(variant: .primary, title:)` | The wide accent glass button that confirms a preview. |
| `RankPill(text:tint:)` | A member rank or tag on a coloured glass pill, as in group member lists and the member tag sheet. |
| `ColorDisc(color:size:) { }` | A disc of size points in a colour that comes from data, around optional content such as the badge circle of an info sheet. |
| `MainWindowBackdrop(radius:)` | The rounded card and glass behind the main window content. |
| `ChatSwitcherPanel() { }` | The dark frosted panel of the recent chats switcher. |
| `ChatSwitcherRing()` | The accent ring around the chosen chat in the recent chats switcher. |
| `BusyIndicator(variant: .connection)` | The spinning ring in the connection status pill. |
| `UpdateCapsule(width:tint:height:) { }` | The glass capsule of the app update button above the chat list, in the update tint, `height` tall (40 by default). |
| `ShimmerScribble(path:width:area:at:)` | A shimmering handwriting line that stands in for loading text. |
| `ShimmerDisc(size:area:at:)` | A shimmering disc that stands in for a loading avatar. |

## Stories and media editor parts

The story editor, the media editors and the media players draw these pieces through contracts. The caller keeps ids, taps and accessibility; slider and segment changes arrive as events.

| Component | Behaviour |
|---|---|
| `StoryAction(variant: .overlay, image:width:height:radius:kind:enabled:selected:) { }` | A dark glass button of the story editor around caller content (an icon, a stencil or a spinner), width by height points with a corner radius; kind tints the glass: plain, accent, confirm, recording or dim. |
| `StoryAction(variant: .tool, image:width:height:enabled:selected:) { }` | A borderless tool button of the story editor toolbar around caller content, width by height points, with a light press fill rounded to the smaller side. |
| `StoryClipStepper(canPrevious:canNext:previousLabel:nextLabel:)` | The previous and next clip buttons on dark glass above a batch of story clips; a tap emits clipStep(-1) or clipStep(1). |
| `StoryEditorLabel(text:kind:)` | One line of text over the story editor in a kind: status and hint under the camera, notice for recording hints and badges, value for adjustment values, heading, option and optionSelected for blur modes. |
| `StoryGlassPanel(radius:kind:centered:) { }` | A dark glass panel of the story editor around caller content (the caption row, the tool strip, badges); kind tints it like StoryAction and centered centres the content. |
| `StorySegments(id:titles:selected:)` | A segmented switch on dark glass in the story editor (capture mode, tint bands, curve channels, adjustment sections); picking a segment emits storySegment(id, index). |
| `StorySlider(id:position:min:max:kind:color:)` | A thin slider of the story editor from min to max at position, filled in its kind (accent, adjust or plain) or a data colour; moving it emits storySlider(id, value). |
| `StoryShutter(state:ring:progress:shift:reduceMotion:)` | The story camera shutter: a ring path around the capture disc for a state (photo, video, holding, handsFree), the recording progress ring while holding and the inner shape shifted by shift points. |
| `StoryTintSwatch(color:selected:size:)` | A round tint choice of size points in the story adjustments: a hex colour, or none for an empty disc, ringed when selected. The caller handles the tap. |
| `StoryBlurGuide(rings:dot:width:height:)` | The radial or linear blur guide over the story preview: up to two dashed rings (records with path, width, height, x, y) and the centre dot at dot, clipped to the preview. |
| `StoryStageBackdrop(width:height:)` | The backdrop under the story preview: a slate blue diagonal gradient with a warm glow at the upper right, width by height, shown wherever the media leaves the preview empty. |
| `StoryCollageSelection(path:width:height:)` | The outline of the selected collage tile over the story preview: path in preview points, inside a width by height preview. |
| `StoryInsetSelection(x:y:size:rotation:handles:width:height:)` | The selection around a round video note inset on the story preview: a ring of size points at x, y, dashed with two resize handles across it at rotation radians when handles is true, solid otherwise, inside a width by height preview. |
| `StoryCurveEditor(grid:line:channel:points:width:height:)` | The tone curve of the story adjustments: the grid and curve paths and the five control points in the ink of channel (0 all, 1 red, 2 green, 3 blue). |
| `StoryHistogram(path:channel:)` | The histogram under the story curve editor, filled with the ink of channel. |
| `StoryNextButton(title:image:width:height:enabled:)` | The Next button of the story editor: the title and a trailing chevron image on accent glass, width by height points. |
| `StoryRecordingClock(text:)` | The recording time over the story camera on a red badge. |
| `StoryEditorBackdrop(width:height:)` | The dark backdrop of the story editor, width by height points. |
| `CanvasGlassPill(title:kind:image:padH:enabled:)` | A 40 point text button of the media editors on dark interactive glass (Cancel, Done, Clear All, Zoom Out, outlines) in a kind: plain, done (blue title), light or accept (accent glass). |
| `CanvasGlassBar() { }` | A dark glass capsule that holds a row of media editor controls (the mode switch, the crop tools). |
| `CanvasHint(text:)` | A one-line hint on dark glass over a media editor (the cut-out hint), at most 300 points wide. |
| `CanvasModeHighlight()` | The faint pill behind the selected mode of the media editor's mode switch; the caller sizes it and drives its matched-geometry move. |
| `CanvasGradientSlider(colors:position:width:checker:)` | A colour channel slider of the colour picker, width points wide: the gradient of colors on a rounded track (over a checkerboard when checker) with a ring knob at position from 0 to 1. The caller handles presses and drags. |
| `CanvasBrushPreview()` | The white disc that previews the brush size over the canvas while it changes; the caller sizes it. |
| `CanvasSizeSlider(position:track:height:)` | The vertical brush size slider at the canvas edge: a tapering track track points tall and a knob at position from 0 to 1, height points overall. The caller handles presses, drags and scrolls. |
| `CanvasFontButton(title:spans:)` | The font picker button of the text tool on dark glass: the font name in its own face (spans) and a disclosure arrow. |
| `CanvasToolPen(tool:color:shade:size:tipAbove:tip:band:)` | One drawing tool in the media editor's tool strip: the pen artwork for tool with its tip in color (when tip, above the body when tipAbove) and a band of size in color fading to shade (when band), 20 by 88 points. |
| `CanvasToolStrip() { }` | The row of drawing tools around caller content, clipped and fading out toward the bottom edge. |
| `CanvasColorWell(color:alpha:)` | The current custom colour of the media editor: a white ring around a disc of color at alpha, 30 points. |
| `CanvasPresetSwatch(color:selected:side:)` | A preset colour of the media editor, side points square: a disc of color, ringed in white when selected. The caller handles the tap. |
| `CanvasPickerSegments(titles:selected:width:)` | The Grid, Spectrum and Sliders switch of the colour picker: titles in width-wide segments over a translucent track with the selected thumb; a tap emits pickerSegment(index). |
| `CanvasColorGrid(cells:columns:rows:width:height:)` | The colour grid of the colour picker: cells (records with hex, label and selected) in columns by rows over width by height points, clipped to a rounded rect; VoiceOver activation emits pickGrid(index). |
| `CanvasCellMark(onLight:)` | The frame around the selected cell of the colour grid, dark over light colours (onLight) and white otherwise; the caller sizes and places it. |
| `CanvasSpectrumKnob(color:)` | The 28 point knob of the colour spectrum: a white disc around the picked color. |
| `CanvasColorPreview(color:alpha:)` | The 64 point preview of the picked colour at alpha over a checkerboard, with rounded corners. |
| `CanvasFixedSwatch(fill:)` | A 32 point quick colour of the colour picker: a disc of fill with a faint ring. The caller handles the tap. |
| `CanvasPickerPanel() { }` | The dark rounded panel of the media editor's colour picker around caller content, with a faint border. |
| `CanvasCutoutSubject(image:width:height:since:)` | The cut-out subject image, width by height points, with the white glow that flashes once from the since time. |
| `StoryViewerPreview(image:)` | The 30 by 40 point story preview at the end of a story viewer row, filled and rounded. |
| `StoryGridCard(width:fill:radius:) { }` | A width-wide card of the story media grid around caller content (the archive note, the empty archive) in fill with radius corners, clipped. |
| `StoryGridScroll(surface:) { }` | The scrolling page of the story media grid around caller content, on a surface: page, card or plain (clear, over the profile). |
| `BusyIndicator(variant: .thumbnail)` | The white spinner on a dark rounded plate over a story tile while it is archived, pinned or deleted. |
| `StoryTileNote(text:size:oblique:)` | The grey italic note in place of a story tile that can't be shown (Unsupported), size points; oblique draws the italic on the span. |
| `StoryTileViews(text:smooth:)` | The white view count in the strip at the bottom of a story tile, with smooth fonts when smooth. |
| `StoryAlbumAddChip(title:ink:)` | The Add Album chip title of the story albums bar: the plus emoji and title in ink. |

## Chat list, profile, settings and Stars pieces

The chat list search, tab bar and header, the empty-chat widgets, the profile and media screens, settings pages and the Stars purchase and gift screens draw these pieces through contracts. The caller keeps ids, taps and accessibility.

| Component | Behaviour |
|---|---|
| `ChatListScrollUpButton()` | The round glass scroll-to-top button over the chat list. |
| `SearchFieldOutline()` | The hairline outline around the chat list header search field. |
| `SearchMessageLayout()` | Chooses the layout of a message search result: fill `slot layout(dialog)`; false is the caption layout, true a dialog row. |
| `MonoforumHolderTag(active:)` | The direct messages tag after a monoforum title in the forum sidebar, inverted when the row is selected. |
| `TopicIconMedia(name:active:size:)` | A forum topic icon the host draws; an emoji that follows the text colour takes `accent`, or `listSelectionText` when active. |
| `TopicIconFilterTag(selected:)` | The tag behind a forum topic icon in the chat list search filter: `surface` by day, white at 10% at night, accent when chosen. |
| `ChatListPreviewThumb(image:spoiler:protected:play:)` | The 16 point media thumbnail in a chat preview line: photo, spoiler and play mark. |
| `WidgetChoiceFrame(fill:border:width:) { }` | The 30 point high capsule of an appearance choice in the empty-chat widget, as wide as its place in the row, in the host's fill and border. |
| `WidgetPreviewFrame(selected:) { }` | The rounded frame around a chat mode preview in the empty-chat widget, accent when chosen. |
| `WidgetNavButton(title:image:next:)` | A glass previous or next button under the empty-chat widget carousel. |
| `EmptyChatCaption(text:bubbled:)` | The empty chat caption, on the service plate when bubbles are shown. |
| `QuickSwitcherRow(selected:strong:alignment:) { }` | A row of the quick chat switcher on the card, or on the selection fill (strong for topics). |
| `UsernameStatusText(text:error:)` | The availability line under a public link field: muted while checking or available, red for an error; links emit link. |
| `FolderTabIndicator()` | The accent underline of the selected folder or search tab. |
| `RoundStoryPicture(name:size:clipped:mask:)` | A round peer picture in the stories strip at size points, clipped while the strip expands, with the host's overlap mask. |
| `LinkCopyPlate() { }` | The rounded plate around a shared folder link and its more button. |
| `BusyIndicator(variant: .tinted, ink:)` | An indeterminate spinner in a data ink (the update capsule's foreground). |
| `TrailingRuleScroll() { }` | A scrolling list with a hairline on its trailing edge (the contacts sidebar). |
| `FillCornerPlate(fill:top:bottom:align:) { }` | A row on a data fill with the host's top and bottom corner radii (shared media list rows), around caller content. |
| `RoundedPicture(name:radius:)` | A host picture with rounded corners of the given radius (thumbnails, map snapshots). |
| `RoundedFill(color:radius:) { }` | A data fill with rounded corners around optional content (a thumbnail placeholder, a progress line). |
| `PillSpans(spans:size:weight:)` | Text spans at a host font size and weight (profile pills, verification chips). |
| `DataDot(color:size:)` | A small round dot in a data colour (an unplayed voice message). |
| `CheckDisc(fill:mark:)` | The filled 22 point selection disc with its check mark, in data fill and mark colours. |
| `DateBand(text:ink:fill:)` | A sticky month heading of a media list on a data fill. |
| `SpoilerDust(rounded:)` | The spoiler particles over a hidden media tile, optionally clipped to the tile radius. |
| `ContentTile(variant: .thumbnail) { }` | The 4 point continuous clip of a media tile around its picture and spoiler. |
| `UnsupportedMediaNote(text:)` | The italic note in a media tile that can't be shown. |
| `DateHeaderBand(tinted:) { }` | The translucent band behind a media grid date heading, clear on a coloured profile. |
| `TrackChip(radius:) { }` | The rounded track chip behind a peer avatar and name (verification), around caller content. |
| `KeyHexText(text:)` | The secret chat key as monospaced hex lines. |
| `BottomRoundedStack(fill:radius:) { }` | A list continuing a card on a data fill with rounded bottom corners. |
| `GlassSegments(titles:selected:position:tint:alpha:)` | The shared media tabs: a fitted segmented control on glass in the host tint. |
| `ActionButton(variant: .emphasized, title:)` | A wide accent glass button with a medium title (connect a provider). |
| `NoteFooter(text:tone:)` | A plain footer note in a tone: muted, secondary or destructive for an error. |
| `StarsPurchaseBadge(count:width:height:)` | The Stars subscription count badge on the purchase sheet's picture (an orange capsule in a card ring). |
| `IconAction(variant: .dismiss)` | A 36-point glass close button with an 18-point radius in a sheet corner (Stars purchase). |
| `PaidMediaArtwork(count:)` | The paid media artwork of the Stars purchase sheet: a blurred picture under spoiler dust with the item count. |
| `InvoicePicture(name:round:)` | An invoice or merchant picture, round when the invoice has a photo. |
| `BodySpans(spans:variant:)` | Body text built from spans with inline images or emoji (a Stars balance). |
| `ContentPill(variant: .track) { }` | A capsule on the track fill around a small avatar and a title (the subscription merchant). |
| `AccentPayButton(title:loading:) { }` | The accent pay button of a purchase sheet around a loading label. |

## Screen and row components

| Component | Behaviour (and the legacy row it replaced) |
|---|---|
| `Screen { }` | InputDataController's scrolling table with `listBackground` |
| `FillScreen(bottom:) { }` | `Screen` whose direct children may fill the rest of the viewport (`fillHeight()`), as `SearchEmptyRowItem` does; `bottom` is the trailing gap (20, or 0 when the entries end without a section) |
| `EmptyState(text:header:icon:loading:)` | `SearchEmptyRowItem`: fills the rest of a `FillScreen`; the icon (`icon.emptySearch`) centred, or the text centred with the header 10 pt above it, or a 35 pt spinner |
| `SearchEmpty(query:)` | what every search shows when nothing was found: `icon.emptySearch`, "No Results Found" and, when something was typed, the sentence that names it, cut at 80 characters. Show it only once the list is loaded and the server has answered this query; until then show `LoadingState` or nothing |
| `SearchEmptyWords(query:)` | the two lines of `SearchEmpty` for a window with its own picture above them, such as the duck |
| `LoadingState()` | InputData's `.loading` entry (`SearchEmptyRowItem(isLoading: true)`) |
| `SectionGap()` | `.sectionId(_, type: .normal)` (20 pt; `.frame(height: 10)` for `.customModern(10)`) |
| `Header(text:, selectable: false)` / `Footer(text:, selectable: false, bold: true)` | `.desc` with `.textTopItem` / `.textBottomItem`; `selectable` is `isTextSelectable`; markdown (`**bold**`, `[label](target)`, as `detectBold` and `.markdown`), emit `link(target)` on a link click: map it to the legacy `linkHandler`; `bold: false` is `detectBold: false` (links only, `**` stays as typed) |
| `Card { }` | A run of `.firstItem` … `.lastItem` rows (20 pt inset, 20 pt corners, clipped) |
| `Row(id:height:enabled:) { }` | GeneralInteractedRowItem container: minimum height, press highlight, emits `open` or `disabled`, and `menu` on right click or Control-click (`menuItems:`); VoiceOver reads it as the legacy row (title as label, other texts as value, disabled when `enabled` is false) |
| `RowIcon(name:)` | `icon:` (natural size, 1 pt below centre, 10 pt before the text) |
| `RowTitle(text:color:enabled:)` | the name |
| `RowTitleDesc(title:desc:enabled:descColor:)` | name + `description:` (48 pt for one line; `descColor` defaults to InputData's `text`); the description is the VoiceOver help |
| `RowValue(text:)` + `RowNext(gap:)` | `.nextContext(value)` / `.next` (gap 3 when only text precedes the arrow) |
| `RowCheck(on:)` | `.selectable(on)`; makes its row a VoiceOver radio button |
| `RowLoading()` | `type: .loading`: the `grayIcon` spinner at the trailing inset, centred |
| `LoadingRow(height:)` | `GeneralLoadingRowItem` (42 pt, centred `text` spinner) inside a `Card` |
| `RowSwitch(on:enabled:controlled:)` / `SwitchRow(title:on:id:enabled:controlled:)` | `.switchable(on)`; the switch is the drawn `Toggle`. `controlled: true` (`Toggle.controlled()`) keeps the switch from moving on click: it moves only when `on` changes, so the `toggle` handler can ask for confirmation first |
| `Switch(on:enabled:)` | a standalone switch anywhere (44x24, the retired `SwitchView`): SwitchMotion spring for the thumb and track colour, the 40x24 lift while pressed, `disabledTrack` and a 0.6 thumb when disabled. Add `.onTap { … }` to make it clickable on its own |
| `Checkbox(selected:selectedImage:unselectedImage:)` | Selection circle: `unselectedImage` (`icon.chatToggleUnselected`) under `selectedImage` (`icon.chatToggleSelected`), which appears with a 0.2 s easeOut fade and a bounce spring from scale 0.2 about its center (mass 5, stiffness 900, damping 88 sped up to 0.3 s) and leaves the same way, on one layer (`Image(unselectedImage).checkmark(selectedImage).selected(selected)`): a toggle changes only that layer's animations. Other pairs: `icon.chatGroupToggleSelected`/`icon.chatGroupToggleUnselected` (media grid; over a hosted cell the document sets `meta liftsContentOverMedia = true` so the circle draws above it), `icon.generalCheck` (alerts). A VoiceOver check box. Callers add `.onTap`, `.pressScale(1.03)` and `.opacity(0.7)` for a disabled row |
| `Radio(selected:selectedImage:unselectedImage:)` | the same control as a VoiceOver radio button (single-choice option lists: DurationOptionItem, giveaway options) |
| `BoxCheckbox(selected:enabled:)`, `BoxButton(title:color:enabled:)` | The desktop box look a skin turns on with `style.modal` box (the document reads it through `meta boxState`): a 22 pt square checkbox with a 2 pt border and 3 pt corners, filled with `accent` and a white check when on; a flat 14 pt semibold text button 34 pt tall with 15 pt side padding and a light tint on hover, for the box footer (Cancel, then the action; `red` only for an attention action) |
| `SelectorRow(title:value:id:arrow:enabled:)` | `.contextSelector(value, items)`: emits `select` on mouse down and `menu` on right click; `arrow` is `!items.isEmpty && !value.isEmpty`; the screen answers both with `ui.menu(event, items)` (`on select(id) { ui.menu("every", [...]) }`, reply `on every(value)`) |
| `LinkRow`, `ActionRow` | common shortcuts |
| `SegmentBar(titles:selected:width:height:id:)` | Equal-width segmented control: `floor(width / n)` items on a `surface` track with 10 pt corners, a `card` pill (8 pt continuous corners, hard edges) inset 2 pt that slides 0.2 s easeOut, titles 13 pt medium `text` when selected and regular `listGray` otherwise, cross-faded 0.2 s and centred with `round`, 1 pt `listGray` separators at 40 % between unselected neighbours, items press-scale 1.03; emits `select(id, index)`; VoiceOver tab group of radio buttons |
| `SegmentFitBar(titles:selected:width:height:padding:id:)` | Content-fitted segmented control (padding 32): items as wide as their medium title + `padding`, centred to half points, the pill inset 6 pt with `height / 2 - 2` corners, both rounded to `height / 2`; the pill moves and resizes to the new item (`matchedGeometry`) |
| `TabStrip(tabs:selected:height:left:right:top:bottom:size:weight:active:inactive:selector:border:id:movable:menu:)` | Horizontal scrollable text tab strip (search tabs, chat list folder tabs without icons): items as wide as their title + `left`/`right` insets, titles `active`/`inactive`, a 1 px `border` line at the bottom, a 6 pt `selector` bar with 2 pt drawn corners (half hidden under the bottom edge) under the selected title that moves and resizes 0.2 s easeOut to the new item; the selected tab is always centred and the strip springs there (m 3, k 1000, c 500, 0.35 s) while the selector moves in the viewport (K-033); emits `select(id, index)`; VoiceOver tab group of radio buttons. A tab is a title or a record with `title` and `label` (VoiceOver). `movable: [lo, hi]` makes tabs `lo..<hi` reorderable with hold-and-drag (`.onMove(hold: true)`), emitting `move(id, from, to)`; `menu: true` emits `menu(id, index)` on right click |
| `Slideshow(page:count:dir:width:height:on:off:id:rtl:) { slides }` | Paged slideshow (Premium features, Instant View slideshows): the content (one slide per `if page == i`, each with its own `.id`) clipped to the frame and swapped with `contentTransition(dir)` (`"pushFromRight"` when the new index is greater, `"pushFromLeft"` otherwise, or `"fade"`), 6 pt page dots 12 pt apart in 15 pt slots centred 8 pt above the bottom (`white` and 50 % white, or `on`/`off`), at most 7 dots with the window sliding 0.2 s easeInOut. Taps: left half `prev(id, page)`, right half `next(id, page)`, the other way round in a right-to-left interface when the page passes `rtl: env.rtl`, a dot `page(id, i)`; a horizontal trackpad swipe past 50 pt sends `next` or `prev`. VoiceOver: a group labelled "Page x of y" (`VoiceOver.Common.PageOf`) with Previous and Next actions, and each visible dot a button with the same label (selected value 1). The 4 s auto-advance is a `time.tick(4000)` source in the screen |
| `DatePicker(title:width:height:glass:label:)` | Date picker capsule (`.glass(radius: 16)`, 124x30 by default) with `title` in 13 pt `text`, one line truncated at the width - 8 and centred on whole points. It taps on mouse down (`tapOnPress`): add `.onTap { … }` at the call site. `glass: false` drops the capsule; `label` is the VoiceOver title (the value is `title`) |
| `PageDots(count:page:width:height:on:off:id:)` | the dots of `Slideshow` alone |
| `MenuRow(title:icon:key:checked:submenu:destructive:enabled:iconSpace:selected:lottie:hot:spans:wrap:iconPlay:)` | One row of an app menu: 28 pt (a 26 pt rounded 7 pt continuous cell inset 5 by 1), 13 pt text with font smoothing at 9 pt (`spans:` draws `Text(spans:)` in place of `title`, no font smoothing unless `wrap:` wraps them; `title` stays the VoiceOver label); `wrap:` wraps the title or the spans within `wrap - 28` (spans whose `title` has a line break keep their two lines) and the row grows to the text height + 8 (after an 18 pt `icon` and 6 pt, or `iconSpace` when another row of the block has a drawable), `lottie:` a `LocalAnimatedSticker` name. `MenuGlyph` draws the skin template or the shared `frames:menu.<name>` source in the row's colour. `iconPlay.play` starts at zero and increases on entry when the last play has finished. The icon returns to its first frame even if the pointer leaves early. Lite mode holds that frame. `menu_check_selected` reads as checked, key equivalent (`⌘C`) in `secondary` at 75 % at the trailing edge, `submenu` arrow `icon.menuMore`, `checked` mark `icon.menuSelected`, `destructive` in `red`, disabled text `secondary` at 75 % and icons at 40 %; hover and press fill `grayIcon` at 15 % with no animation, press springs to 1.03; `selected` shows the fill (keyboard selection, open submenu); a VoiceOver menu item, "checked" as value. Width: a menu is as wide as its widest row (at least 100), rows fill it |
| `MenuSliderRow(slider:speed:hot:label:pick:slide:) { icon }` | the volume and playback-speed row of an app menu (`SliderContextMenuItem`; legacy `VolumeMenuItemView` is deleted): the speaker lottie (muted at 0), then a 2 pt band in `slider.line` from tick to tick, 2x6 ticks with rounded caps at both ends and at the legacy middle (`(width - 20) * mid / span - 1`), and a 6x10 `text` blob with 3 pt drawn corners at `10 + f * (width - 20) - 5`, placed by `grow` shares under `pixelCenter("shares")`. An invisible `Slider(knob: 20)` 3 pt to the left takes the press, drag and VoiceOver; values snap within 0.08 to the ends and the middle; it emits `menuSlide(pick, value)` (`ui.menu` keeps the value in `slide` so the blob follows at once, then sends `menuRow` `slider`) and `menuRow` `sliderStart`/`sliderEnd` around a press |
| `Menu(items:selected:hovered:icons:plays:)` | the rows of an app menu (`ui.menu`, `LoomMenuPresenter`): records `title`, `spans` (rich title, not cut), `wrap` (fixed-width wrapping title, not cut), `lottie`, `image`, `key`, `checked`, `destructive`, `enabled`, `items` (a submenu), `separator`, `avatar` (a peer row, legacy `ContextSendAsMenuItem`: a 35 pt row with the 25 pt `avatar` image from the menu's image source, `ring` the 1 pt accent ring 2 pt around it, the title and the grey `status` line 14 pt below it, `lock` the grey `icon.menuLock` after the title with 15 pt more width); `badgeSpace` (an account row, legacy `ContextAccountMenuItem`: the 18 pt `image` avatar and a trailing 40 pt slot holding `badge`, an 11 pt semibold `accentText` count on an `accent` capsule 20 pt high, 4 pt side padding, at least 20 pt wide); titles over 30 characters cut to 27 + `...`; rows `menu.<index>` emit `menuPick(index)`; `selected` is the keyboard selection, `hovered` the row under the pointer. The menu page supplies skin templates and Lite mode in `icons` and each row’s replay number in `plays`; icon-less rows of a separator block with a `lottie` icon get `iconSpace` (legacy `hasDrawable`). 5 pt above and below |
| `MenuSeparator(color:)` | `AppMenuSeparatorItem`: a 5 pt row with a 1 pt `grayIcon` at 14 % line inset 14 pt. A contract (menu family): a skin draws its own spacing and insets |
| `MenuRowFrame(title:pick:enabled:selected:height:wrap:value:) { }` | The contract around a `MenuRow`'s content: the cell's side padding, height, selected fill, hover and press feedback, corner shape and outer inset. It emits `menuPick(pick)` and carries the menu item role; `MenuRow` keeps the icon, title and accessories |
| `OptionsList(options:spacing:inset:)` | Vertical option list (intro/promo option lists): records `image`, `title` (13 pt medium `text`), `text` (13 pt `secondary`, 5 pt below), optional `infoImage` drawn over the text and `links: true` (markdown links, `emit("link", url)`); texts start `inset` (40) after the image, options stack `spacing` (20) apart; each option reads as one static text (title, value text) |
| `OptionItem(image:title:text:inset:infoImage:links:)` | one option of `OptionsList` |
| `PreciseSliderRow(value:id:markers:showValue:valueDetail:editable:label:)` | `PrecieSliderRowItem` (GeneralRows), the continuous `LinearProgressControl` slider with a 3 pt track and a flat 20 pt knob.<br>• Height: 40 pt bare, 60 pt with `markers` or `showValue`, 68 pt when `editable`.<br>• `markers: ["1", "100"]` puts grey labels at the track ends; `showValue` puts a centred 14 pt value above it.<br>• `editable` turns the value into an accent pill with an optional `valueDetail` at 0.72 opacity. The pill has a hover, the legacy 1.03 press spring and emits `edit(id)`; the knob turns white.<br>• Emits `update(id, value)` with the raw 0…1 position while dragging and on release (nothing on mouse-down), so pass the host's own `value`.<br>• VoiceOver: the row is one slider. Its label is `label` (the header above the card) or "first – last", and its value is `showValue` or a percentage. Steps are ±0.1, with Up/Down actions and Set Price when editable |
| `StepSliderRow(value:steps:id:markers:label:)` | `SelectSizeRowItem` (`.modern`): 70 pt with titles, 40 pt without, 12/14 insets (pad a bare `StepSlider` for other insets); the engine draws it as `SelectSizeControl` did (drag, liquid-glass lift, overshoot settle, 0.42 s delayed commit, VoiceOver slider). A step is a title string or `["title": t, "image": "icon.x", "label": voiceOverValue]`; `markers: [11, 15]` draws the small and large "A". Emits `select(id, index)` `label` names the slider for a screen reader; without it the name is the first and the last step. |
| `SegmentRow(title:subtitle:titles:selected:id:enabled:)` | `LockdownRuleRowItem`: title (row font, 2 lines) and grey subtitle with a compact `Segments` of 68 pt per title + 6 at the trailing edge, 12/14 insets; when the text would get less than 180 pt the control moves under it (12 pt gap, trailing). Emits `select(id, index)` |
| `RowSeparator(inset:)` | the row border (inset = icon width + 10 after icon rows) |
| `InputRow(text: $slot, id:, placeholder:, limit:, secure:, counter:, multiline:, label:, inline:)` | `.input` (InputDataRowItem `.modern`): 12/14 insets, 40 pt for one line, grows with the text; the field is the Swift text editor (`LoomPlainInputField`, the editor under the chat composer) or the secure field, emits `input(id, text)` on every change and `submit(id)` on Return; `limit` is the hard limit, `counter: true` shows the remaining characters (UTF-16, from two thirds of the limit, red when over) like `hasTextLimitation`; `multiline: true` with a `limit` lets a long text grow on Linux and Windows too, where a field is one line without it; `label` is the name a screen reader says for a field without a placeholder; a failed validation calls `ui.shake(id)`, as `.fail(.fields([id: .shake]))` |
| `SearchRow(text: $slot, id:, placeholder:)` | Search row (LanguageController, time zones): 50 pt tall, a 30 pt `SearchField` inset 14 pt each side and centred, `SearchField.Search` as the default placeholder; emits `search(id, text)` on every change (`""` when cancelled) and writes the bound slot. Put it first in a `Card` with a `RowSeparator()` under it, as `.firstItem` |
| `SecretInputRow(secret:, id:, length:, placeholder:, limit:, counter:)` | `InputRow` for a passcode, phrase or password: the secure field is a `.secretField(secret)` without a text binding, so the text never enters a state slot or an event; the screen's host reads it with `LoomView.secretField(secret)`. Emits `input(id, length)` on every change (the length only) and `submit(id)` on Return; `length` is the screen's copy of that length and feeds the `counter` like `InputRow` |
| `RichInputRow(text: $slot, id:, entities:, placeholder:, limit:, counter:, transforms:, linkHosts:, placeholderLines:, emoji:, play:)` | `InputTextDataRowItem` (`.singleItem`): 12/14 insets, the text `inner width − 4` wide, 16 pt for one line, grows with the text; the field is the app's `UITextView` (`LoomRichInputControl`) showing `entities` (records `type`, `offset`, `length` in UTF-16: bold, italic, code, pre with `language`, strikethrough, underline, spoiler, quote with `collapsed`, url with `url`, mention with `peer`, customEmoji with `fileId` and `text`, date with `date`; `LoomRichText` converts them to and from `ChatTextInputAttribute` and `MessageTextEntity`), with Cmd+B/I/… when `transforms`, links limited to `linkHosts`; emits `input(id, text, entities)` on every change and `submit(id)` on Return; `limit` only feeds the counter (no hard limit, as legacy), which `counter: true` shows from two thirds of the limit once the text wraps; `placeholderLines: 0` lets an empty field grow to its wrapped placeholder (legacy `fitPlaceholderHeight`); `emoji: true` adds the emoji button (`hasEmoji`) that inserts a picked emoji at the caret; `play: "still"` shows custom emoji on one frame (`playAnimation: false`, `.framesCount(1)`), the default `"loop"` loops them |
| `ReactionInputRow(text: $slot, id:, entities:, placeholder:, level:, builtin:)` | ChannelSettingsUI `ReactionsRowItem` (`.firstItem`, the channel reactions editor): the same `UITextView` at 18 pt, 14 pt from the leading edge and laid out as wide as the card (legacy `blockWidth`), clipped at the card's trailing edge; the row is the 18 pt text's `sizeFittingWidth` height plus 12/12; custom emoji play once (`.onceEnd`); only non-alphanumeric typing (legacy `filterEvent`); an in-app paste inserts the copied text with `unique(isPremium: true)`; custom emoji (file IDs not in `builtin`) past the `level`-th are drawn at 0.5 opacity (nothing is dimmed while `level` is nil); emits `input(id, text, entities)` and `submit(id)` as `RichInputRow`. A per-screen library edits the live field at the caret with `LoomRichInputControl.find(in:id:)`, `insert(_:at:)` and `removeCustomEmoji(_:)` |
| `PeerRow(id:avatar:title:status:statusColor:value:badge:mark:markWidth:leftMark:trust:selected:selectable:checked:height:photo:enabled:select:picked:passLeft:deleting:deletable:tag:tagColor:tagTap:switchable:on:actions:button:)` | `ShortPeerRowItem` in `.modern` cards (`.plain` interaction): the `avatar` image (`peer:<id>` from `peers.get`, served by the screen's image source with the letters fallback) of `photo` pt at the inner inset, the medium 14 title and the 13 pt `status` (in `statusColor`, `accent` for online) placed as `TextNode` lays them out, `value` (`.context(text)`) grey at the trailing inset, `badge` (an image 2 pt after the title, 1 pt down, centred in legacy's 16 pt `PremiumStatusControl`: `icon.peerVerified`, `icon.peerPremium`, `icon.peerScam`, `icon.peerFake`, shown as `<badge>Active` when `selected`), `mark` (a `Media` source in place of `badge`, `markWidth` × 16: `peerStatus:<id>` is the app's own `PremiumStatusControl` for emoji statuses), `leftMark` (a 16 pt `Media` before the title, `peerStatus:<id>:left`, the verification icon; it moves the title, not the status), `trust` (appended to the VoiceOver label: Scam, Fake, Verified); `peers.get` records carry `badge`, `mark`, `markWidth`, `leftMark` and `trust`, `selectable`/`checked` (`.selectable(checked)`: the accent check, a VoiceOver radio button). Rows are `height - 1` tall: separate them with `RowSeparator(inset: photo + 10)`, and the `Card` adds the last row's point. Disabled rows grey their texts and draw the avatar at 0.8. A pressed row shows nothing; it emits `open` on mouse up, or `disabled`, and `menu` on right click. Variants (E-038, the other `ShortPeerItemInteractionType`s and `GeneralInteractedType`s): `select: "left"` / `"right"` with `picked` is `.selectable(interaction, side:)`: the selection circle (`Checkbox`), left at the inner inset with the content 34 pt further right, or at the trailing inset; a tap emits `pick` (right, or left with `passLeft`) or `open` (left). `deleting` (with `deletable`, default true) is `.deletable`: the red `deleteItem` button at the inner inset (`deleteItemDisabled` on a disabled row, which ignores clicks) with the content 38 pt further right; the button emits `remove`, the row's own tap does nothing. Both appear with legacy's animation (`transition("bounce")`: fade 0.2 and scale spring from 0.1; `transition("slideLeading")`: from x = -24 with a fade, 0.2 s easeOut) and the content slides with the host's 0.2 s easeOut; pass the matching separator inset, `RowSeparator(inset: photo + 10 + (select == "left" ? 34 : 0) + (deleting ? 38 : 0))`. `tag` + `tagColor` is `.contextColored(text, color)`: the label in the colour on 20 % of it, 5 pt side padding, capsule; `tagTap: true` makes `tag` or `value` clickable (`badgeAction`, scale on click) and emit `tag`. `switchable` + `on` is `.switchable`: a switch at the trailing inset, a tap emits `toggle`. `actions: [{id, icon, label}]` are `RightActions`: image buttons 10 pt apart, 10 pt from the trailing edge, emitting `action(rowId, actionId)`. `button` is `CustomAction`: the accent capsule (medium 13 in `accentText`, 8x4 padding) 10 pt from the trailing edge, emitting `button`. VoiceOver: a select row is a check box; a deleting row has a Remove custom action, else `button` |
| `EditablePhoto(image:size:radius:progress:upload:camera:id:label:overlay:press:)` | `PeerInfoPhotoEditableView` over a peer avatar (community, account and group photos): `image` (`peer:<id>`) at `size` (90), the editable overlay clipped to `radius` (default round): the `overlay` fill (`#00000099`, 60 % black; the account editor's camera cap is `#00000066`) and the `camera` icon (`icon.profileEditPhoto`), dimmed to `press` (0.8) while pressed. With `progress` (0...1, nil when idle) it uploads: the camera fades out (0.2 s), the fill turns 60 % black (legacy `RadialProgressContainerView`), `upload` (the picked photo) fades in under the overlay, and the white 40 pt `RadialProgress("fetching")` ring with its cancel cross sits in the centre; nothing dims while pressed. A tap emits `open` with `id` in both states, so the screen picks a photo or cancels the upload. Picked photos reach the document only as names minted by the host's `LoomPickedImages` (`picked:<n>`, never a file path): a bounded store (2 images by default, oldest dropped) that is the screen's image source, forwards every other name to its `fallback`, and is freed with the screen |
| `StickerHeader(source:text:size:)` | `AnimatedStickerHeaderItem` (`.legacy`, the Lottie header of Business, Premium and privacy screens): a `size` (120) `Media` centred 10 pt from the top, the 13 pt grey text centred 10 pt below it, 10 pt bottom inset. The host sets `controller.media` (`context.loomMedia`) |
| `StatsChart(chart:detail:)` | FeatureScreensUI `StatisticRowItem` / `StatisticSkeletonRowItem` / `StatisticLoadingRowItem` (`.singleItem`): a `Card(trailing: 0)` padded 14×12 pt composing native Loom `Chart`, `ChartPreview` (10 pt above), and `ChartLegend` (or a centred 30 pt `Spinner` in 338 pt height when `chart.state == "error"` and `chart.error == ""`). `chart` is a record of `LoomAppDataChartStore` (`state` is `chart`, `skeleton`, `error`, or `empty` to omit the card); `detail` is an optional zoomed-in record keyed by `chart.source`. Emits `statsChartZoom(source, x)` and `statsChartZoomOut(id)`; put `Header(text: title)` above it as `.desc(.textTopItem)` |
| `ImageButton(image:width:height:background:hover:highlight:radius:scale:enabled:selected:hoverImage:highlightImage:tint:hoverTint:cursor:animated:)` | Image button: the image centred on device pixels in `width` x `height` (0 = the image size), `background`, `hover`, `highlight` (also while `selected`), `radius`, `scale: 1.03` (0.97 scales down); no press dim; `enabled: false` stops hover, press and taps and shows the normal background and image even when `selected`. `hoverImage`/`highlightImage` swap the image on hover/press (`highlightImage` also while `selected`), `tint` tints while pressed, `hoverTint` tints on hover; image changes cross-fade over 0.2 s (`animated: false` disables animation). `cursor` sets the hover cursor. Proven in `tools/component-lab buttons image*` |
| `TextButton(title:size:weight:color:background:hover:highlight:radius:width:height:padH:padV:scale:enabled:selected:image:imageRight:mirrorImage:gap:highlightColor:subtitle:subtitleColor:subtitleSize:textOffsetX:textOffsetY:cursor:loading:)` | Text button: one line of `size`/`weight` text in `color`, centred in `width` x `height` or padded by `padH`/`padV` (the total of both sides, so 15 points on each side is `padH: 30`), an optional `image` left (text 1 pt up) or right with `gap` (6), placed with `round`; states as `ImageButton`; `enabled: false` draws the title at 50 %. `highlightColor` tints text when pressed or `selected`, `subtitle` is a second line (1 pt below the title, `max(10, size - 2)` regular in the title colour at 80 % unless `subtitleColor`/`subtitleSize`; lines centred, or left-aligned next to an image), `textOffsetX`/`textOffsetY` shift the label. `loading: true` takes no taps and, after 0.25 s, swaps the title for a `ButtonSpinner` in `color` (18 pt at a height of 36 or more), keeping the size. Proven in `tools/component-lab buttons text*` |
| `Overlay(hover:highlight:animated:enabled:)` | Transparent hit area over its `ZStack` siblings, filling the stack, with `hover` and `highlight` backgrounds drawn above the content, no press dimming, `animated: true` (0.25 s easeOut), `enabled: false` stops hover, press and taps. Add `.onTap`, `.onHover { … hovering … }` and `.accessibility(label)`. Proven in `tools/component-lab overlay` |
| `DropZones { … }` / `DropCard(title:desc:targeted:)` | Drop cards (hosted by `DraggingView` through InputDataUI's `ui.dropzones` / `LoomDropZones`): `DropZones` stacks its cards 8 pt from the edges and 8 pt apart, each `ceil(free / n)` tall (`ceilShares()`), and fades in and out over 0.25 s easeOut (`if dragging { DropZones { … } }`); each `DropCard` is an 18 pt continuous-corner `card` box with a 2 pt `separator` border (`accent` when `targeted`), the 18 pt `secondary` title and the 16 pt medium `text` description as one 2-line, middle-truncated, centred text, rounded to whole points. Attach `.onDropHover { … hovering … }` and `.onDrop { … files … }` to each card and `.dropKinds(…).onDropHover { dragging = hovering }` to the screen. Proven in `tools/component-lab dropzones` |
| `Quote(text:color:size:icon:)` | A chat block quote (`TextInputAttributes.quote`, `TextViewBlockQuoteData(colors: .init(main:), space: 4)`) around one paragraph: the text inset 8 pt left and 20 pt right on a `color` fill at 10 %, a 3 pt `color` bar on the leading edge, 3 pt corners, the 10 pt quote mark (`icon`, default `icon.quote`, the app's `Icon_Quote`) 4 pt from the top-trailing corner, the block 3 pt below the top like the legacy layout; wraps at the width minus 28 pt like chat text. Collapsing and the dashed two-colour bars are not covered yet |
| `CodeBlock(code:language:color:fill:size:copyIcon:)` | A chat code block (`TextViewBlockQuoteData(isCode: true, header:)`, a `.Pre` entity): `code` in the medium monospaced font inset 8 pt left and 20 pt right below a 22 pt header band (`color` at 20 %) with `language` in medium `color` 8 pt from the leading edge and the 16 pt copy mark (`copyIcon`, default `icon.copyCode`, the app's `Icon_CopyCode`) 3 pt from the top-trailing corner, all on `fill` (default `color`; the app passes black in dark themes) at 25 %, a 3 pt `color` bar on the leading edge, 3 pt corners, 3 pt above. Truncate `language` yourself (legacy `prefixWithDots(15)`); copying on a header click is the screen's `onTap` |
| `InputError(text:)` | the red error text of a row with `error:`, placed after the card; fades in |
| `ErrorLabel(text:shown:)` | Inline error label (AuthUI): one line of regular 13 pt `#ff3b30` in a 16 pt row, centred on whole points; `shown` fades it in and out over 0.2 s easeOut. Keep the last `text` while hiding so it fades out with its text; nothing is built while `text` is empty. Proven in `tools/component-lab remaining error*` |
| `TextSeparator(text:height:)` | Centred separator ("or" between two actions): the 13 pt `secondary` text centred in `height` (40) with a 60 pt 1 pt `separator` rule 10 pt on each side at `floor(height / 2)`. Proven in `tools/component-lab remaining separator*` |
| `ThemeStrip(themes:selected:)` | `ThemeListRowItem` (AutoNight, Appearance): a `ScrollView(.horizontal)` strip, 74 pt tall with the 12 pt card insets, a 5 pt leading and 10 pt trailing gap, cells of 90 pt that widen to 130 pt for a long title. `themes` is a list of records `id`, `title`, `image` (`theme:<key>`, served by SettingsUI's `LoomThemeThumbnails`), and optional `loading`, `platform` and `isNew`. A caller can supply `slot card(theme)` to render its own theme records. The cell whose `id` is `selected` is revealed (centred when it isn't fully visible). A mouse wheel moves the strip and passes to the page at either end (`wheel: "pass"`). Put it in `Card(trailing: 0)` |
| `ColorStrip(colors:selected:hex:add:id:transparent:band:line:ring:field:fieldLine:)` | WallpaperUI `WallpaperColorPickerContainerView`'s 38 pt band over the colour picker (`ColorPicker`): a `band` (`surface`) fill with 1 pt `line` (`separator`) rules at top and bottom (`transparent: true` drops both, as `useTransparentBackground`); `colors` (`#rrggbb` strings) as 30 pt swatches 5 pt apart from x 10, y 4, the `selected` one ringed by a 26 pt circle with a 2 pt `ring` border, swatches and ring coming and going with `softGrow|softShrink` (keyed by index, so a removal drops the last swatch and recolours the rest over 0.25 s easeOut, as legacy); a 30 pt hex field (`field` fill, 1 pt `fieldLine` border, radius 15) taking the rest of the width, its `TextField` bound to `hex` (`[#0-9a-fA-F]`, 7 characters) and a close button (`icon.stickerPanelClear`, 5 pt from the right); while `add` and fewer than 4 colours, an add button (`icon.wallpaperColorAdd`) 10 pt from the right. Layout changes move over 0.2 s easeInOut. Emits `select(id, index)`, `hex(id, text)`, `remove(id)`, `add(id)`; the screen owns the colours. The text field's id is `<id>.hex` |
| `ThemeCard(id:title:image:selected:loading:platform:isNew:)` | `HorizontalThemeView`: an 80x55 card, radius 10, over its title in a cell that is 10 pt wider than the title and at least 90 pt wide, on `surface` (`card` for platform themes without a file), a 78x53 thumbnail (the `preview` slot replaces it with drawn content), a 1 pt `separator` or 2 pt `accentSelect` border, a 20 pt `grayIcon` spinner while `loading`, the `icon.newBadge` 4 pt from the top-right corner, and the 12 pt title (medium `accent` when selected, cut off after 120 pt) centred at the bottom. Only the card takes clicks, with no press feedback: `open` and `menu` with its id. VoiceOver reads it as a radio button |
| `NavigationBar(title:status:back:height:fade:glass:) { … }` | Navigation bar (title medium 14 `text`, `status` 13 `secondary`, centred over the whole bar on device pixels), `back: true` puts `BarBack()` first; the children are the bar items in an HStack 12 pt from the edges (`{ BarBack() Spacer() BarTextButton(title: "Done") }`); `fade` draws the edge fade under it; `height` defaults to 64. Put it on top of the page body (`ZStack(alignment: .top)`): it slides with the page on push, pop and swipe back |
| `ModalPage(height:title:subtitle:close:closeImage:rightImage:rightChrome:rightText:accept:cancel:buttons:cancelStyle:enabled:footer:glass:header:bar:fadeHeader:fade:eventless:hideTitle:extraImage:cancelLeft:loading:destructive:acceptHidden:acceptImage:acceptImageInset:shadow:) { content }` | Modal chrome (K-031): the content (laid out over the whole `height`) under a clear-black-black-clear mask with stops 0, `header / height` (0 with `fadeHeader: false`), `1 - bar / height` (1 without `accept`) and 1; over it `ModalHeader` and, with `accept`, `ModalButtons`. Use it as the whole page of a `LoomDocumentModal` sized content + 56 + 60. `ModalHeader(title:subtitle:close:closeImage:rightImage:rightChrome:rightText:glass:height: 56)` is the header of `modal.chrome.loom`: the medium 14 title (2 lines, centred, whole-point centring) or, with a subtitle, the title ending 1 pt above the middle and the 13 pt secondary subtitle 1 pt below it; the close button (`icon.modalClose`) and a chrome right image are 36 pt glass circles 10 pt from the edges (`ModalChromeButton`), a plain right image is its own size, a right text is medium 13 in a 36 pt glass pill of text + 28 (`ModalTextChrome`); the title is measured at width - 40 - twice each chrome button. `ModalButtons(accept:cancel:layout:glass:height: 60)`: `single` an accent glass pill 40 high, 20 pt from the sides at the top of the bar, `accentText` title; `glass` two 40 pt pills sharing width - 50 with a 10 pt gap, cancel in `text`, accept accent; `plain` with a cancel: both titles in accent, 50 high, accept 30 pt from the trailing edge and cancel 30 pt before it; `plain` without a cancel: the title centred over the whole bar. `cancelStyle: "filled"` gives the glass layout's cancel a `text@0.1` capsule (`text@0.16` pressed) instead of glass; `enabled: false` draws the accept title at 0.5 and ignores taps; `footer` is 12 pt secondary markdown centred 15 pt above the bar's bottom, with `bar: 40 + text height + 30`. Buttons press-scale 1.03 **Events:** the close button emits `close`, the right button `right`, accept `done`, cancel `cancel`, the extra button `extra`. The header and the bar swallow clicks that miss their buttons; `eventless: true` lets them reach the content behind. `fade: false` drops the mask and draws edge fades instead (`background`@0.7 to clear on header when `fadeHeader`, 0.6 smootherstep on bar). `hideTitle` fades the title out 0.2 s easeOut, as `hideTitle: !active` with `fadeHeader: active`. Accept states (`LoomModalController` `buttonState`, `updateFooter`): `loading` swaps the title for a 20 pt spinner and stops taps, `acceptHidden`, `destructive` (red glass tint, or a red background without glass), `acceptImage` (`acceptImageInset` 6 before the title), `shadow` (`shadow(radius: 8, y: -3, path: false)`). `extraImage` adds the 40 pt extra action after a `single` accept with an 8 pt gap, `cancelLeft` puts a `plain` cancel at 20 pt from the leading edge. A right text button or a plain right image narrows the title by twice its width. |
| `EdgeShadow(color:edge:)` | Edge gradient from `color` at alpha 0 to `color` at 70 % of the length, solid at `edge` (`"bottom"`, `"top"`, `"trailing"`, `"leading"`). `color` keeps its own alpha (`color(.card, opacity: 0.6)`). Give it a `.frame` |
| `Wallpaper(colors:rotation:pattern:intensity:phase:invert:canvas:)` | Chat wallpaper: one colour is opaque, two colours draw a linear gradient with `rotation`, three or more draw the morphing gradient (`phase`), and `pattern` (a named image from the theme or the screen's image source: requested once per name, drawn when it arrives, cancelled with the element) blends with `softLightBlendMode` at abs(`intensity`) %, or opaque and unblended in dark themes and over one colour (`invert` overrides the theme), tiled across the width at `max(500, height)` when there are several colours, otherwise aspect-filled; `pattern` alone is the image over what is behind. **`Wallpaper()`** (no `colors`) is the host theme's own `backgroundMode` (`LoomTheme.wallpaper` or the lazy `wallpaperProvider`, asked once per theme and only by documents that draw it; the app passes `theme.backgroundMode` and `AnimatedGradientBackgroundView.sharedPhase`): plain and tiled draw `.card`, a photo is the image aspect-filled; `phase:` overrides the shared phase. **`canvas: "screen"`** (or `[w, h]`) draws it at the screen size from the element's top-left, clipped to the element: `ZStack { Wallpaper(canvas: "screen"); bubble }.cornerRadius(10, curve: "continuous").clip()` |
| `MediaSpoiler(revealed:) { pills }` / `SensitivePill(title:icon:)` / `PricePill(amount:)` | InlineMediaGrid `MediaInkView` over a media tile: the `MediaDustView` dust (`particles(style: "spoiler")`, 20 pt past the tile, so clip the tile) with the pills centred by `round` like `center()` and cut out of the dust; `SensitivePill` is its private `SensitiveView` (30 pt `ultraDark` capsule, white `icon` (`icon.mediaSensitive`) 10 pt in, medium 13 white title 5 pt after it, 10 pt trailing; a title wider than the tile truncates instead of legacy's clipped pill); `PricePill` is `PaidContentView` (the `star_currency_new` emoji span and " amount" in medium 13 white, 10 pt each side). component-lab `mediaspoiler` 0 px day and night (E-162.3) |
| `BarTitle(title:status:height:)` / `BarFade(height:)` | `TitledBarView` alone; the EdgeEffectView gradient (`background` at 0.6, smootherstep fade over the bottom 60 %) |
| `GlassButton(image:size:width:height:tint:tintAlpha:appearance:interactive:enabled:)` | Glass image capsule: the image centred in a `size` (40) glass capsule (`width`/`height` override it), `tint`/`tintAlpha`/`appearance` as `.glass`, and the press lift and drag stretch (`interactive`, on by default). Callers add `.onTap` |
| `TrimTimeline(t:id:label:)` | the former TelegramMediaUtils `VideoScrubberView` (video editor and story creation timelines), drawn: the 48 pt video trim timeline with a 40 pt thumbnail strip (radius 9, white 0.1 behind), the dimmed (black 0.8) outside of the trim, the trim frame with its handles and grips (white, yellow while trimmed or dragged), a 2 pt white playhead with a shadow, resize cursors over the handles, and a slider (collapsed: button) VoiceOver element labelled `label` (default `VoiceOver.Media.TrimmedRange`) with Previous/Next actions. `t` is the record of the `videoTrim.state(id)` source (a `VideoTrimTimeline` of TelegramMediaUtils builds it: geometry, thumbnails keyed `videoTrim:<id>:<generation>:<index>` for the host's `VideoTrimLoomBinding` image source, the trim frame path, the playhead). The playhead moves between a play and the next pause as one linear keyframe run (with a hold before it for a track that starts later), so playback never republishes the document. It runs from left to right in a right-to-left interface too. **Events:** `trimPointer(id, phase, value)` (`press`/`release` with x in the timeline, `drag` with the translation since the press), `trimSelect(id)` (VoiceOver press on a collapsed track) and `trimKey(id, name)` (`left`/`right` from the VoiceOver actions); forward them with `on trimPointer(id, phase, value) { videoTrim.pointer(id, phase, value) }` and so on, and route Left and Right from `on key` to `videoTrim.key`, and Return and Space too when a collapsed track can be selected (`videoTrim.key` selects it). Declare the source with the timeline width, `videoTrim.state(id, width, height, adjoining)` (height defaults to 48; `adjoining` is a neighbouring track's `[x, y, width, height]` in the timeline's coordinates that the playhead also spans; give overlapping tracks `.zIndex`), so the document is the one place that knows the width (the host timeline's `setWidth` and its thumbnail request follow it). The seek starts on the press, handles trim after 3 pt of drag, as `onDrag` does |
| `Waveform(peaks:width:height:from:to:progress:color:outside:played:bars:)` | A voice waveform: bars `bars.width` (2) wide every `width + gap` (1) points, `min`…`max` (2…11) tall by peak (0…1), centred or at the bottom with `alignment: "bottom"`, corners `radius` (1). Bars whose centre lies in `from`..<`to` take `color`, the others `outside`; the in-range part left of `progress` points is drawn in `played`. One `Path` per colour; only a change of peaks, size or range rebuilds the paths. |
| `StoryRing(count:unseen:size:active:close:live:rounded:colors:lineWidth:seenWidth:spacing:loading:upload:)` | A story ring `size` points square: one gradient arc per story, a whole circle or a rounded square (`rounded`) when the stories don't fit as segments, `spacing` (0…1) closing the gaps, 30 replicated loading dashes and an `upload` (0…1) arc that both fade the ring out. The theme has the colours, also for its black and white palettes (`storyUnread`, `storyClose`, `storyLive`, `storyRead`): pass only the facts. `colors` replaces the unread and the close friends pair, for a profile with its own colours. |
| `TrimWaveform(levels:width:height:)` | The audio waveform a `TrimTimeline` draws in its strip when `t.wave` holds the track's loudness peaks (0 to 1, ten per tile): dark blue tiles with 2 pt light blue bars, each tile laid out as a 40 pt square filled into its share of the strip. Replaced the story editor's CoreGraphics waveform tiles. |
| `BarBack(image:glass:)` / `BarImageButton(image:glass:enabled:)` | `BackNavigationBar` / `StackedBarView` with one image button form a 40x40 glass capsule (`StackedBarView.pillHeight`) with the image centred on device pixels; `BarBack` uses `icon.navigationBack` (`Icon_NavigationBack` in `text`). Callers add `.onTap` |
| `BarTextButton(title:glass:enabled:loading:)` | Navigation bar text pill: medium 14 `text`, 40 pt tall, the title width + 20 pt, in a glass capsule. A title change resizes the pill and moves it in 0.2 s easeOut. `loading: true` hides the title, keeps the pill width (at least 40 pt), centres an 18 pt `Spinner` on whole points, and stops taps. A crossfade between two items is `.opacity(x).animation(duration: 0.2, curve: "easeOut")` on both |
| `BarTextLoading(title:)` | Hidden title + centred 18 pt `ButtonSpinner` in `text`, used inside `BarTextButton` while `loading: true`; the pill keeps its width |
| `ButtonSpinner(color:size:)` | The one button spinner: the `InfiniteProgress` arc, `size` 18 with a 2 pt line (1.5 pt under 16), in the button's ink (`accentText` default), fading in after 0.25 s so a quick call never flashes. VoiceOver reads it as `VoiceOver.Common.Loading`, so a pending button's value is "Loading". Used by `ModalWideButton`, `BarTextLoading`, `TextButton(loading:)` and the modal chrome |
| `ButtonLoading(loading:color:size:) { … }` | Wraps a custom button label: while `loading` the label fades out after 0.25 s and a `ButtonSpinner` takes its place at the same size. Add `.disabled(loading)` to the button |
| `ChatListRow(id:avatar:title:text:date:pinned:muted:label:)` | Compact chat-list style row with circular avatar, bold title, preview line, trailing date and pinned/muted badges; emits `open` with `id` |
| `SegmentText(title:subtitle:)` | Title and secondary subtitle stack used inside `SegmentRow` |
| `SegmentBarItem(title:selected:separator:width:height:)` / `SegmentFitItem(title:selected:separator:height:padding:pill:)` | Individual segment cells inside `SegmentBar` and `SegmentFitBar` |
| `TabStripItem(tab:index:selected:height:left:right:top:bottom:size:weight:active:inactive:selector:id:menu:)` | Individual scrollable tab item inside `TabStrip` |
| `DatePickerLabel(title:width:height:label:)` | Centred truncated label inside `DatePicker` |
| `StickerHeaderContent(source:size:bottom:)` | Animated sticker `Media` centred with bottom spacing inside `StickerHeader` |
| `MenuPeerRow(title:avatar:status:ring:lock:enabled:selected:pick:)` | Peer row item used inside `Menu` |
| `ShimmerBlock(radius:background:color:shine:fill:band:vertical:within:at:)` | Loading skeleton rectangle with animated `gradient(type: "shimmer")` sweep |
| `Glare(radius:curve:color:within:at:)` | Diagonal highlight glare sweep over a card or badge |
| `InviteLinkButton(title:id:enabled:)` / `InviteLinkBox(id:text:url:copy:menu:textColor:state:short:usage:usageColor:avatars:usageShift:)` / `InviteLinkRow(id:url:title:status:expires:start:expired:revoked:limited:paid:)` | Invite link action button, copyable URL box with usage avatars, and invite link list row with expiry `FireTimer` |
| `GiftCard(g:width:height:catalog:selected:)` / `GiftRow(gifts:width:perRow:inset:catalog:selected:fit:)` / `GiftPill(p:)` / `GiftPriceBadge(b:min:)` / `GiftTon(t:side:)` / `GiftTransferHeader(h:)` | Star Gift grid row, collectible card, status ribbon pill, Star price badge, TON icon and the unique gift transfer/buy/confirmation header (state record in `stars.gift.transfer.header`) |
| `WalletAmountHero(hero:width:intro:)` / `WalletCollectibleHero(hero:art:width:)` / `WalletDetailsTable(table:receipt:label:intro:)` | Wallet transaction amount hero with digit roll, collectible hero card, and key-value details table |
| `ModalBarEdge(edge:height:)` / `ModalHeaderEdge(height:visible:)` / `ModalEventCatcher(height:eventless:)` / `ModalTitleSide(close:rightImage:rightChrome:rightText:)` / `ModalWideButton(title:color:height:enabled:background:highlight:action:loading:image:imageInset:capsule:shadow:)` / `ModalWideButtonBody(...)` | Helper chrome views used by `ModalPage`, `ModalHeader` and `ModalButtons` |

## Page kits

A settings page or a form is a description: `SettingsPage(sections: [ … ])` or `FormPage(sections: [ … ])` takes a list literal of `PageSection` records, each with a list of `PageRow` records, and builds the same views a hand-built page has (`SectionGap`, `Header`, `Card`, rows, `RowSeparator`, `Footer`), so the pixels, element tree, accessibility and keyboard focus match it.

The compiler unrolls the description with `inline for`: each row compiles to the component its kind names, so a kit page costs what the hand-built page costs. The types check it: an unknown or missing field is a compile error. Fields that read state stay live.

```
state settings = nil from archive.settings()
func keepFolders() = settings.keepArchivedFolders ?? false
on toggle(id) { archive.set(id, !keepFolders()) }

SettingsPage(sections: [
    ["header": l10n("Archive.Folders.Title"), "footer": l10n("Archive.Folders.Desc"), "rows": [
        ["kind": "switch", "id": "folders", "title": l10n("Archive.Folders.Text"), "on": keepFolders()]]]
])
```

| Kit | What it builds |
|---|---|
| `SettingsPage(sections:ready:gap:table:)` | `SettingsScreen` with each section `gap` (20 pt, `sectionGap`) below the last; `ready: false` shows the empty page while data loads. `table: true` gives every header and footer the 5 pt table spacing of the old TableView pages (`settings.general` uses `gap: 16, table: true`). A trailing block goes after the sections |
| `FormPage(sections:ready:)` | `Screen` with the first section 10 pt from the top, as InputData forms are |
| `FillFormPage(sections:ready:bottom:)` | the same sections in a leading column inside `FillScreen(bottom:)` (20 pt), for a page whose old body was `FillScreen { VStack(alignment: .leading) { … } }` (`channel.reactions`) |
| `FillPage(sections:ready:bottom:)` | the same sections straight in `FillScreen(bottom:)`, with no column, for a page whose old body was `FillScreen { SectionGap().frame(height: 10) … }` (`settings.notificationexception`) |
| `SettingsSection(section:gap:)` | one section, for a page that is partly hand-built |
| `PageRows(rows:trailing:inset:)` | one `Card` of rows with separators between the visible ones |

`PageSection` fields: `header`, `footer`, `rows`, `hidden` (the whole section and its gap), `gap` (the space above it), `tight` (the tight header and footer), `table` (the table header and footer spacing for this section only), `trailing` (the card's `trailing`), `inset` (the separators' inset; 34 after icon rows), `error` (an `InputError` under the card), `bold` (false: the footer's markdown keeps links only, as `Footer(bold: false)`), `footerId` (the footer's element id), `footerColor` (the footer's text colour, `listGray` by default), `plain` (true: the footer's text is plain, as `Footer(...).markdown(false)`), `id` (tells custom sections apart in `slot section(s)`).

| Row `kind` | Row | Fields | Event |
|---|---|---|---|
| `switch` | `SwitchRow` | `title`, `on` or `value: $slot`, `enabled`, `controlled` | `toggle(id)`; with `value` the switch writes the slot itself |
| `link` | `LinkRow` | `title`, `value` | `open(id)` |
| `value` | title, `RowValue`, arrow | `title`, `value`, `arrow` (true) | `open(id)` |
| `selector` | `SelectorRow` | `title`, `value`, `arrow`, `enabled` | `select(id)` |
| `action` | `ActionRow`, or `KitStateAction` when `arrow` or `loading` is set | `title`, `color` (`accent`), `enabled`, `arrow` (false; a trailing arrow), `loading` (a trailing spinner) | `open(id)` |
| `check` | title and `RowCheck` | `title`, `on`, or `value: $slot` with `option` | `open(id)`; with `option` the row writes it to the slot |
| `input` | `InputRow` | `value: $slot`, `placeholder`, `limit`, `counter`, `multiline` (false), `inline` (false; the placeholder stays in the line, for a row under a header) | `input(id, text)` |
| any other | the caller's `slot row(r) { … }` | any `PageRow` field | yours |

Every row takes `id` (required; the element id and the event argument) and `hidden`; switch, selector and action rows take `enabled`, and a disabled one emits `disabled(id)` (write `on disabled(id) { }` to ignore it). Answer the events with `on toggle(id)`, `on open(id)` and `on select(id)` in the document.

A link, value, action or check row takes `event`: `"select"`, `"toggle"` or `"open"` (the default) names the event its tap sends, so radio choices and navigation rows in one page reach different handlers. `settings.autonight` sends its mode checks as `select(id)` and its other rows as `open(id)`. Only these three names are allowed, because `emit` takes a literal.

- **Custom rows.** A kind the kit doesn't know goes to the caller's slot: `SettingsPage(sections: [ … ]) { slot row(r) { CategoryRow(id: r.id, title: r.title, value: r.value) } }`. The slot sees the row record, and conditions on its fields fold.
- **Custom sections.** A section without `rows` goes to `slot section(s) { … }`: a hand-built card in the kit's gaps, headers and footers.
- **Bindings.** `"value": $flag` on a switch, check or input row writes the slot with no handler. An app setting is read from a source and written back in the handler.
- **App settings without Swift.** With the app data layer (`import settings`, its allow-listed keys): `state on = false from settings.get("<key>")`, the row `"id": "<key>", "on": on`, and `on toggle(id) { settings.set(id, !on) }`. A link row whose id is a screen id opens it with `on open(id) { ui.push(id) }`.
- **Limits.** `sections` and each `rows` must be list literals (a list known only at run time is a compile error; use `for` with hand-built rows). A computed value used by many rows goes in a `func`.
- **Variants.** Sheets with in-body buttons, a hero over sections, peer lists and tile grids have their own kits below (`loom docs prelude/kit-variants`).

### Kit variants

The variants below cover the layouts the first kit pass left hand-built. Each one is off by default: a new block kind, a new optional field or slot, or a thin root that shares the block renderer, so a screen that doesn't use it compiles to the same bytes. `InfoSheet`'s own parameters are not folded at compile time, so a new root never becomes an `InfoSheet` parameter; it is a sibling component that unrolls the same blocks.

#### Alert body: `InfoColumn`, `message` and `buttons`

A small alert or prompt whose buttons sit in the body: a centred message, optional content, then glass pill buttons side by side or stacked. `InfoColumn(blocks:ready:color:bottom:)` is `ScrollView { VStack(alignment: .leading) { blocks; content } }` on `color` (`background`), with no space under the last block unless `bottom` is set. It takes every `InfoSheet` block.

```
on button(id) { if id == "primary" { emit("primary") } else { emit("secondary") } }

InfoColumn(color: bgColor, blocks: [
    ["kind": "message", "id": "info", "text": l10n("StoryMedia.Album.New.Info"), "color": infoColor, "align": ""],
    ["kind": "name", "gap": 20],
    ["kind": "buttons", "gap": 20, "buttons": [
        ["id": "secondary", "title": l10n("Modal.Cancel"), "color": cancelColor],
        ["id": "primary", "title": l10n("StoryMedia.Album.New.Ok"), "tint": "accent"]]]
]) { slot custom(b) { Card { InputRow(text: $name, id: "name", limit: 16) } } }
```

| `kind` | Builds | Fields |
|---|---|---|
| `message` | a centred `Text` in a centred `VStack` with `pixelCenter(align)` | `text`, `color` (`text`), `font` (`body`) or `size` + `weight` (`medium`), `align` (`floor`; `""` for plain `pixelCenter()`, `round`), `markdown` and `selectable` (with `font` only), `inset`, `top`, `bottom` |
| `buttons` | `ModalWideButton`s in glass capsules (`radius: 999`), in an `HStack(spacing: 10)` or, with `stack: true`, a `VStack(spacing: 10)`, padded 20 at the sides and `bottom` (20) below | `buttons` (`InfoPill`: `id`, `title`, `color` (`accentText`), `tint` (none, or `accent`, `red`), `label` (an explicit accessibility label), `loading` (true swaps the title for the delayed spinner while a write the pill started is pending)), `stack`, `spacing` (10), `inset`, `bottom` |

A pill's tap emits `button(id)`; answer it with `on button(id)` and forward to the screen's own events (`emit("primary")`, `emit("pick", index)`, or `emit("press", index)` for the host). `buttons` may be computed at run time, so a popup with one to three buttons builds the list in a `func`. Examples: `webapp.popup`, `stories.media.albumname`, `alerts.startup`, `webapp.emojistatus_permission` (a custom account header, a markdown selectable message).

#### Hero over sections: `section`, `lottie` and `pill` blocks

A sheet or page with a hero (a sticker header, an avatar, a line of text) followed by ordinary settings sections. A `section` block draws one `PageSection` exactly as `SettingsPage` does (header, card of `PageRow`s or the caller's `slot section(s)`, error, footer), so the rows, custom rows (`slot row(r)`) and custom cards of the page kits work under a hero. `InfoSheet` and `InfoColumn` forward both slots. For a page whose old root was `Screen { … }`, use `InfoColumn(bottom: 20)`: it builds the same `ScrollView { VStack(alignment: .leading) { …; Spacer(20) } }`; for `FillScreen(bottom:)` use `InfoSheet(bottom:)`.

```
on button(id) { emit("primary") }

InfoColumn(bottom: 20, blocks: [
    ["kind": "lottie", "source": "frames:app.police:loop", "text": l10n("Report.AdditionText"), "color": "text"],
    ["kind": "section", "gap": sectionGap, "section": ["rows": [
        ["kind": "input", "id": "comment", "value": $comment, "limit": 128, "counter": true]]]],
    ["kind": "pill", "id": "send", "title": l10n("Report.Complicated.SendReport"), "gap": sectionGap]
])
```

| `kind` | Builds | Fields |
|---|---|---|
| `section` | `SettingsSection(section:)` with no gap of its own (the block's `gap` is the space above) | `section` (a `PageSection`: `header`, `rows`, `footer`, `id`, `trailing`, `inset`, …) |
| `lottie` | `StickerHeader`: a `Media` sticker over a centred 13 pt line, padded 20/10/8 | `source`, `text`, `size` (120), `color` (`listGray`) |
| `pill` | a full-width 40 pt glass accent `TextButton` (`glass(radius: 20, tint: .accent)`), `margin(h: inset, top:, bottom:)` (10, 10); emits `button(id)` | `title`, `id` (`button`), `inset`, `top`, `bottom` |

A hero the blocks don't draw (an avatar with a span title, two avatars) is a custom block. Examples: `report.complicated` (both pages: the comment page from blocks, the reason list as a custom section with its own header), `webapp.transferdata` (custom hero, a `section` with a header and a custom card of radio rows).

#### Peer lists: `LazySection` and `LazyRows`

A long list of fixed-height rows (members, blocked users, groups in common) in a `Card(trailing: 0)`: a lazy `List` framed to `count × height`, a `RowSeparator(inset:)` after every row but the last and a 1 pt tail under it, and optionally `.loadMore`. `ListSection` keeps its eager rows; this is the lazy sibling, so screens on `ListSection` keep their bytes.

```
on loadMore(id) { blocklist.loadMore() }

LazySection(items: data.peers, height: 50, inset: editing ? 104 : 66, header: l10n("ChannelBlacklist.Blocked"), token: count(data.peers), loading: data.loading) {
    slot row(p, i) {
        PeerRow(id: p.id, avatar: p.avatar, title: p.title, status: statusText(p.status), height: 50, photo: 36, deleting: editing)
    }
}
```

| Kit | Builds |
|---|---|
| `LazySection(items:height:key:inset:header:footer:token:loading:)` | `Header` (when `header` isn't empty), `Card(trailing: 0) { LazyRows }`, `Footer` |
| `LazyRows(items:height:key:inset:token:loading:)` | `List(spacing: 0) { for item, i { slot row(item, i); RowSeparator(inset:) or Spacer(1) } }.frame(height: count × height)`, with `.loadMore(loading:token:)` when `token` isn't nil. Rows are keyed by `item[key]` (`id`); without a `row` slot each item is a `ListRow` |

The `row` slot gets the item and its index, so a row's taps and menus can send the index (`emit("memberMenu", r.id, section, i)`). A lead row in the same card ("Add…") goes before `LazyRows` in a hand-built `Card(trailing: 0)`. Examples: `peer.blocklist`, `peer.members` (two sections with headers between them).

## Info sheets

A modal info or confirm sheet is a list of blocks: `InfoSheet(blocks: [ … ])` takes `InfoBlock` records and builds the scrolling body. The host draws the title, the close button and the bottom buttons from `meta button`, `meta cancelButton`, `meta closeButton` and `meta buttonLayout`, as for any modal. Blocks unroll at compile time like page-kit rows, so a sheet costs what a hand-built one costs, and its pixels match.

```
meta presentation = "modal"
meta button = "Feature.OK"
meta returnKey = "primary"

import navigate
import ui

on primary() { ui.done() }
on link(url) { navigate.url(url) }

InfoSheet(blocks: [
    ["kind": "sticker", "source": "frames:app.duck_empty:loop", "size": 100, "gap": 20],
    ["kind": "title", "title": l10n("Feature.Title"), "top": 15],
    ["kind": "text", "text": l10n("Feature.Text"), "color": "secondary", "top": 10],
    ["kind": "options", "id": "options", "gap": 20, "options": [
        ["id": "one", "image": "icon.featureOne", "title": l10n("Feature.One.Title"), "text": l10n("Feature.One.Text")],
        ["id": "two", "image": "icon.featureTwo", "title": l10n("Feature.Two.Title"), "text": l10n("Feature.Two.Text"), "links": true]]]
])
```

| `kind` | Builds | Fields |
|---|---|---|
| `sticker` | `Media` centred, or full width with `height` | `source`, `size` (100), `height`, `circle` + `badge` (a coloured disc behind it), `tint`, `mediaId` (the media element's id inside a disc) |
| `icon` | `Image` centred, optionally in a disc | `source`, `size` (90), `circle`, `badge`, `label` |
| `title` | centred title | `title`, `font` (`title`) or `size` + `weight` |
| `heading` | title, a line break and a 13 pt description in one text | `title`, `text`, `split` (`"\n"`), `color` (`secondary`), `markdown`, `font` or `size` + `weight` |
| `text` | centred paragraph; links emit `link(url)` | `text`, `color` (`text`), `font` or `size` (13), `markdown` (true) |
| `card` | a `Card` holding a paragraph | `text`, `markdown`, `bottom` (11), `trailing` |
| `options` | icon, bold title and description per option | `options` (`InfoOption`: `image`, `title`, `text`, `id`, `links`, `selectable`), `spacing` (20), `font` (`medium`, or `headline` for 40 pt icon columns) |
| `box` | a rounded box with a title and a paragraph | `title`, `text` |
| `button` | an accent capsule button; emits `button(id)` | `title`, `radius` (20), `id` (`button`), `loading` |
| `gap` | only its `gap` | |
| any other | the caller's `slot custom(b) { … }` | any `InfoBlock` field |

Every block takes `id`, `hidden`, `gap` (space above it), `inset` (side padding, 20) and `top`/`bottom` (padding). `InfoSheet` takes `card: true` (card background), `bottom` (space under the last block, 20), `ready` (false draws nothing while data loads), `clear: true` (no background) and `close: "<image>"` (a glass close button over the top-left corner that emits `dismiss()`).

- **Custom blocks.** `InfoSheet(blocks: [ …, ["kind": "warning", "id": "warning"] ]) { slot custom(b) { if b.id == "warning" { Warning() } } }`. Conditions on block fields fold.
- **Limits.** `blocks` and every `options` list are list literals; text inside them may read state and stays live. A list known only at run time goes in a custom block with a `for`.

## List pages

A searchable list of data is `ListPage(items:query:)`: a search field, then the rows the search matches, `SearchEmpty` when none do, or an empty-state text when the list itself is empty. The rows come from a run-time `for`, so `items` may be any list the document computes from a source.

```
import newsSettings
import ui

state query = ""
state current = "en"
func rows() = map(newsSettings.languages(), l => ["id": l.code, "title": l.title, "check": l.code == current])
on open(id) { ui.done(id) }

ListPage(items: rows(), query: $query, match: ["title"], placeholder: l10n("SearchField.Search"))
```

| Kit | Builds |
|---|---|
| `ListPage(items:query:match:key:placeholder:empty:emptyId:loading:limit:separators:header:footer:top:ready:answered:)` | `Screen` with a `SearchRow` bound to `query`, then `ListSection`, or `SearchEmpty` when the query matches nothing, `loading` is false and `answered` is true (pass false when the list failed to load). With `match` (the item fields to search), it keeps the items whose fields contain the query, ignoring case; without it the document filters `items` itself. A trailing block goes after the list |
| `ListSection(items:key:empty:emptyId:loading:limit:separators:header:footer:)` | `Header`, a `Card` of rows (at most `limit`, 200) or the `empty` text (id `emptyId`) when there are none and `loading` is false, and `Footer`. Use it alone for a list without search |
| `ListRows(items:key:separators:)` | only the rows, for a hand-built card |
| `ListRow(item:)` | a `Row` with `icon`, `title`, `value`, `check` (a check mark when true) and `arrow`; a tap emits `open(id)` |

Rows are keyed by `item[key]` (`id`). Draw other rows with `slot row(item) { PeerRow(…) }`, and add a row after the last one with `slot footer(items) { … }`.

## Typed library bindings

Declare parameters and their types in `TelegramLibraries.json` and run `python3 -B tools/loom-bindings gen`. The generated closure receives parameters in declaration order. Actions accept up to seven parameters followed by `LoomCall`. Pure functions accept up to four and return a `LoomValueConvertible`. A missing required integer or a value that fails decoding skips the closure. A refused pure call returns `nil`. Omitted optional parameters decode to Swift `nil`.

## Shared side effects

Bundled screens copy, share and open Premium through app functions, never through a per-screen library action.

- `ui.copy(text, l10n("Share.Link.Copied"))` copies and shows the notice over this screen's window; without the second argument it copies silently.
- `ui.share(url)` opens the share picker over this screen's window.
- A write awaits its async library function directly (`try { await lib.fn(args) } catch err { … }`) and shows its wait in the control that started it: a button's `loading`, a row's `pending`, `.busy(cond)` on a custom control (design guidelines 2.10 and 2.11). The library only replies or fails; the document shows the error.
- `navigate.premium("noAds")` opens the Premium page with this screen's window and analytics context; the argument is the source `promo_screen_show` reports.

## Metrics worth knowing

- **Text:** chat text metrics (`TelegramTextLayout`). Line height is `floor(ascent + descent)`, spacing is `floor(0.12 × height)`, baselines are floored, there is no font smoothing and positioning is subpixel.
- **Fonts:** row titles 14 pt, headers and footers 11.5 pt, descriptions 13 pt.
- **Vertical offsets:** row text sits 1 pt above centre; a value before an arrow sits 2 pt above; icons sit 1 pt below.
- **Modals:** content starts at `LoomModalController.contentTopInset` (46 pt), 10 pt tighter than legacy by decision. Content flows behind the header and the bottom button.
