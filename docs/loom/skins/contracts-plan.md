# Every Loom screen on skin contracts

Owner decision, 2026-12-16: the whole app draws through skin contracts. Every core `.loom` screen, calls included, composes contract components and holds only logic; a platform skin (Telegram Desktop, Windows, Linux, iOS) replaces the contracts and brings a theme, delivered over the air. Nothing is checked by hand: a lint counts what is left, and each finished wave is locked by CI.

The [skin architecture](architecture.md) describes component contracts, inheritance through `extends`, verification and branch checks.

As of 2026-12-17, the coverage lint finds zero raw visual uses in 935 core documents and the branch lint has no exceptions. The registry contains 1,413 contracts. These counts measure the migration. Each platform still needs visual review and behavior tests for its overrides.

## 1. Where we start

The first coverage baseline on beta (`8a451d5372`) includes the skin architecture, new media drawings and menus. The coverage lint parsed all 784 core documents, with no fallback scans or shadowed contracts.

| | Count |
|---|---|
| Core documents (`packages/*/Sources/*/Loom/*.loom` excluding tests and mocks) | 784 |
| Documents with no raw visual markup | 262 |
| Prelude components, including contracts | 202 |
| Components defined inside core documents (1,368 distinct names) | 1,495 |
| Contracts | 5 |
| **Raw visual uses (the coverage baseline)** | **12,877** |

Core documents contain 5,738 layout calls, 4,383 drawing views, 3,047 prelude calls, 2,369 local component calls, 524 content views, 490 engine controls, 309 module calls and 3 contract calls.

| Kind | Uses | Largest |
|---|---|---|
| Drawing views | 4,383 | `Text` 2,176, `Image` 1,131, `Rect` 666, `Span` 117, `Divider` 92, `Circle` 67, `Path` 71, `Svg` 60 |
| Colour modifiers | 3,830 | `.color` 2,179, `.background` 1,054, `.fill` 244, `.gradient` 147, `.pressColor` 93 |
| Font modifiers | 2,289 | `.font` 2,096, `.smoothFonts` 93, `.monospaced` 50 |
| Shape modifiers | 1,885 | `.cornerRadius` 1,111, `.glass` 294, `.border` 211, `.mask` 145, `.backdrop` 58 |
| Engine controls | 490 | `Button` 248, `TextField` 70, `Spinner` 49, `Slider` 26, `SearchField` 23, `RadialProgress` 22 |

Components defined inside screens account for 8,552 uses. The remaining 4,325 appear in screen bodies.

The prelude components used by the most documents include `Card` (175), `SectionGap` (142), `RowSeparator` (129), `Row` (109), `RowTitle` (92), `ImageButton` (91), `FormPage` (72), `Footer` (59), `TextButton` (59), `SettingsPage` (58), `Header` (57), `PeerRow` (50), `FillScreen` (47), `Screen` (45), `RowNext` (39), `RowSpinner` (32), `RowIcon` (29), `InfoSheet` (27). The leaves among them (`Card`, `Row`, `RowTitle`, `Header`, `Footer`, `PeerRow`, ...) become contracts almost for free: their built-in implementations already exist. The page and sheet kits (`FormPage`, `SettingsPage`, `InfoSheet`) stay compositions of contracts.

Refresh the numbers with `tools/lint-skin-coverage --waves --packages --documents`; `--json --inventory` adds component usage and per-document counts.

## 2. Principles of the set

- **Leaves and frames are contracts; composites are not.** A contract is the smallest piece a platform designs differently (a row title, a row accessory, a section card). Composites such as `SwitchRow`, `SettingsPage`, `InfoSheet` or `ListPage` stay prelude components built only from contracts, so they skin through their parts and the set stays learnable.
- **Semantic props, not styling.** A contract takes roles and kinds (`role: .secondary`, `kind: .destructive`), never colours, radii or font sizes chosen by the core screen. Existing components whose parameters are styling (`ImageButton` has 17, `TextButton` 26) get a semantic contract; the old component stays a prelude wrapper until its last caller moves, then it is deleted.
- **Three role primitives absorb the long tail.** `Label(text, role)`, `Icon(name, role, size)` and `Surface(role, shape)` replace the remaining raw `Text`, `Image` and `Rect` with `.font`, `.color`, `.background` and `.cornerRadius`. Roles are closed lists declared in `contracts.json`, so a skin restyles every caption, badge fill or card surface at once. A piece that a platform would lay out differently gets its own contract instead of a role.
- **Feature families stay small.** A feature contract exists only where the feature draws something no shared contract covers (a call control, a story progress bar, a gift card). Everything else in a feature screen uses the shared families.
- **Locked screens use protected contracts.** Wallet, payments, auth, passcode and recovery screens never take an imported skin. Their contracts are marked `protected`, so only official skins restyle them.

## 3. The contract set

147 contracts in 18 families. ✓ marks the five that `skin-arch` already built; † marks contracts that `skin-arch` plans (header panels, composer strips, tab bar).

| Family | # | Contracts (from today's component or hand-drawn pattern) |
|---|---|---|
| Role primitives | 4 | `Label` (raw `Text` with `.font`/`.color`), `Icon` (raw `Image` with tint), `Surface` (raw `Rect`/`.background`/`.cornerRadius`/`.border`/`.glass`), `Separator` (`Divider`, hand-drawn hairlines) |
| Navigation and chrome | 10 | `Page` (`Screen`, `SettingsScreen`, `FillScreen`, `SettingsColumn`), `NavBar` (`NavigationBar`, `BarTitle`, `BarFade`), `NavBackButton` (`BarBack`), `NavBarButton` (`BarImageButton`, `BarTextButton`, `BarTextLoading`), `Toolbar` (editor and gallery tool bars), `TabBar`†, `TabStrip` (`TabStrip`, `TabStripItem`), `SegmentedControl` (`SegmentBar`, `SegmentFitBar`, `Segments`), `PageDots` (`PageDots`, `Slideshow` dots), `SidebarItem` (folder sidebar, AI sidebar rows) |
| Lists | 12 | `Card`, `SectionGap`, `Header`, `Footer` (`Footer`, `KitFooter`), `Row`, `RowSeparator`, `RowIcon`, `RowTitle`, `RowTitleDesc`, `RowAccessory` (`RowNext`, `RowCheck`, `RowSwitch`, `RowValue`, `RowSpinner`, `RowTrailing`, row badges), `PeerRow`, `TextSeparator` |
| Controls | 14 | `PrimaryButton` (`ModalWideButton`, `InfoButton`, `ButtonLoading`, hand-drawn accept buttons), `TextButton`, `IconButton` (`ImageButton`, `GlassButton`), `Chip` (pills, tokens, `InfoPillButton`), `Switch`, `Checkbox` (`Checkbox`, `BoxCheckbox`), `Radio`, `Slider` (`Slider`, `StepSlider`, `StepSliderRow`, `PreciseSliderRow`), `Stepper`, `TextInput` (`InputRow`, `SecretInputRow`, `RichInputRow` chrome, `TextField`), `SearchField` (`SearchRow`, `SearchField`), `CodeInput` (`CodeField`, `KeyEntry`, passcode dots), `DateButton` (`DatePicker`, `DatePickerLabel`), `Dropdown` (selector buttons that open a menu) |
| Feedback | 14 | `AlertMessage` ✓, `AlertOptions` ✓, `AlertActions` ✓, `Toast` (`alerts.toast`), `Tooltip` (`app.tooltip`), `ProgressBar`, `ProgressRing` (`RadialProgress`, `InfiniteProgress`, download rings), `Spinner` (`RowSpinner`, `ButtonSpinner`, `Spinner`), `EmptyState` (`EmptyState`, `LoadingState`, `LoadingRow`), `Skeleton` (`ShimmerBlock`, `Glare`, hand-drawn skeletons), `Badge` (`MenuBadge`, NEW and limit badges), `Counter` (unread and count bubbles), `FieldError` (`InputError`, `ErrorLabel`), `Banner` (`InfoCard`, `InfoBox`, inline notices, the update banner) |
| Containers | 14 | `ModalChromeHeader` ✓, `ModalChromeFooter` ✓, `ModalChromeBox` ✓, `ModalChromeClip` ✓, `ModalChromeBackdrop` ✓, `ModalChromeDim` ✓ (the box, its clip, the blur backdrop and the plain dim of `modal.chrome`, now in LoomNative), `ModalPage`, `Popover`, `Menu`, `MenuRow` (`MenuRow` and the tone, media and strip rows), `MenuPeerRow`, `MenuSliderRow`, `MenuSeparator`, `Scrim` (`Overlay`, dimming layers), `DropZone` (`DropZones`, `DropCard`), `Quote`, `CodeBlock`, `QrCard` (wallet, share link, QR studio) |
| Identity | 8 | `Avatar` (size, shape, online dot, story ring, upload state), `AvatarStack`, `PeerTitle` (name with its badges), `PeerBadge` (verified, premium, emoji status, scam, fake, bot), `PeerStatus` (online, last seen, members), `EditablePhoto`, `ProfileHeader`, `ProfileAction` |
| Intro and info pages | 3 | `IntroHeader` (`StickerHeader`, `StickerHeaderContent`, `InfoSticker`, `InfoIcon`, `InfoTitle`), `IntroText` (`InfoText`, `InfoMessage`, `InfoRichMessage`, `InfoHeading`), `FeatureItem` (`OptionItem`, `InfoOptionItem`, premium perk rows) |
| Media chrome | 9 | `PlayerBar` (`audio.playerbar`, video controls), `SeekBar`, `VolumeControl` (`media.volume`), `MediaCaption`, `MediaSpoiler`, `MediaBadge` (`SensitivePill`, `PricePill`, duration and size badges), `MediaThumbnail`, `VoiceWaveform`, `Wallpaper` |
| Chat | 18 | `BubbleFrame`, `BubbleMeta` (time, edited, read marks, views), `ReplyHeader` (reply and forward headers), `ServiceMessage`, `DatePill`, `UnreadSeparator`, `ReactionChip`, `InlineButton` (bot keyboards), `PollOption`, `ChatHeaderTitle`, `TypingIndicator`, `HeaderPanelStrip`†, `ComposerPanelStrip`†, `ComposerAccessory` (reply, edit and forward previews), `ComposerButton` (attach, emoji, send, voice), `ScrollToBottom`, `ChatSearchBar`, `EmptyChat` |
| Chat list | 6 | `ChatListRow` (`ChatListRow`, `ChatListRowHighlight`, archive row), `UnreadBadge` (count, muted, mention, reaction), `FolderTabs`, `ChatListHeader`†, `ConnectingStatus` (`main.connecting`), `DownloadsCapsule` |
| Calls | 6 | `CallControlButton`, `CallTile` (video tile, name, mute, speaking ring), `CallParticipantRow`, `CallHeader` (title, timer, encryption key), `VoiceLevel` (`VoiceBlob`), `CallBackdrop` |
| Stories | 6 | `StoriesStrip`, `StoryProgress`, `StoryHeader`, `StoryControls`, `StoryReplyBar`, `StoryViewerRow` |
| Wallet | 5 | `AmountHero` (`WalletAmountHero`), `TransactionRow`, `AssetRow`, `AddressPill`, `WalletActionButton` |
| Stars and gifts | 7 | `GiftCard` (`GiftCard`, `GiftPill`), `GiftPriceBadge`, `GiftHeader` (`GiftTransferHeader*`), `StarsAmount` (`GiftTon`, star and TON amounts), `BalanceHeader`, `PurchaseOption`, `TransactionHeader` |
| Premium and boosts | 4 | `PremiumHero`, `PlanOption`, `LevelBar` (boost levels), `LimitBar` |
| Auth | 2 | `PhoneInput`, `QrLoginCard` |
| Settings, mini apps and statistics extras | 5 | `BrowserBar`, `MiniAppHeader`, `ThemeCard` (`ThemeCard`, `ThemeStrip`), `ColorStrip`, `ChartCard` (`StatsChart`, storage usage bars) |

Composites that stay prelude components and skin through their parts: `SettingsPage`, `FormPage`, `FillPage`, `FillFormPage`, `SettingsSection`, `PageRows`, `KitRow`, `SwitchRow`, `SelectorRow`, `LinkRow`, `ActionRow`, `SegmentRow`, `ListPage`, `ListSection`, `LazySection`, `InfoSheet`, `InfoColumn`, `OptionsList`, `GiftRow`, `InviteLinkBox`, `InviteLinkRow`, `ProfileIdentityCard`.

Each contract gets its `contracts.json` entry (family, version, summary, parameters, events, ids, roles, sizes, protected, sample) when its wave creates it. `skins/desktop-base` implements it only when the desktop look differs.

## 4. The coverage lint

`tools/lint-skin-coverage` counts raw visual markup in core screens. It runs in `tools/tgprecommit` for `.loom` changes and in CI's `package-deps` lint job, next to `tools/lint-native-ui`, and next to `tools/lint-skin-branches`, which checks for skin-specific branches. Its self-test is `tools/tests/test_lint_skin_coverage.py`.

- **Scope:** `packages/*/Sources/*/Loom/*.loom` without `*.test.loom` and `*.mock.loom`. Contract implementations live in the prelude and `skins/`, outside it. A core document that defines a component with a contract's name would shadow the contract for that screen and bypass every skin, so the lint fails on it.
- **A raw use** is a call of a drawing view (`Rect`, `Circle`, `Path`, `Svg`, `Text`, `Span`, `Image`, `Divider` and their aliases) or an engine control (`Button`, `Toggle`, `TextField`, `SearchField`, `Slider`, `Spinner`, `Progress`, `Segments`, ...), or a colour, font or shape modifier (`.color`, `.background`, `.fill`, `.gradient`, `.tint`, `.font`, `.bold`, `.cornerRadius`, `.border`, `.shadow`, `.glass`, `.blur`, `.mask`, ...) on any view, a contract call included: restyling a contract from a core screen is a skin branch too.
- **Neutral:** layout containers (`VStack`, `HStack`, `ZStack`, `Spacer`, `ScrollView`, `List`, `Grid`, ...), `if`, `for`, `slot`, `content`, layout and behaviour modifiers (`.padding`, `.frame`, `.opacity`, `.animation`, `.onTap`, ...), content views (`Media`, charts, 3D, `Particles`, `Waveform`, `VoiceBlob`, `StoryRing`) and calls of prelude, module and local components.
- **Gate (owner policy, approved 2026-12-17):** `tools/lint-skin-coverage.baseline.json` holds the count per file and kind. `--ci` fails only on raw markup in a document of a wave marked done (see Waves) and on a core screen that defines a contract component. Growth anywhere else prints a warning with each file, kind and line and exits 0, because moving Swift UI into new Loom documents adds raw markup until contracts exist for it. `--update-baseline` only lowers the ceilings; `--update-baseline --accept-new` records a renamed or split screen and refuses any growth of a kind's total. `--accept-growth` is the only way to raise a ceiling, and only for growth the owner approved: it sets the baseline to the current counts and prints every ceiling it raised.
- **Waves:** `tools/lint-skin-coverage.waves.json` assigns every document (by `<Package>/<screen id>`) to its wave. `--waves` prints each wave's documents and raw uses. A wave marked `"done": true` fails CI on any raw use in its documents, whatever the baseline says.
- **Parsing:** a document the parser can't read (only possible with syntax newer than the tool) is counted by a token scan and listed, so the gate keeps working while the parser catches up.

Hard-coded metrics (`.padding(14)`, `.frame(height: 50)`) are not counted yet. They become tokens and contract sizes during the waves; a later `--metrics` count can gate them the same way.

### Converting labels and separators

Run `tools/skins/convert --diff` to preview candidates. Pass one or more core screen paths to narrow the preview. The converter uses the coverage parser and matches named fonts, weights and colors against the built-in `Label` and `Separator` roles. It skips rich text, dynamic styles, custom accessibility, unknown modifiers, component name conflicts and parse errors.

Run `tools/skins/convert --write <screen.loom> ...` on the selected files. Review the diff, including the semantic roles. Compare the same fixtures before and after in light and dark mode for each skin, and check accessibility separately. Re-run `tools/lint-skin-coverage` and lower the ceilings for the converted screens. The converter leaves the baseline and golden shots alone.

## 5. Waves

Waves follow what users see most. Each wave creates the contracts it needs (a contract made earlier is reused), moves its screens, and ends at zero raw uses in its documents. The expected drop is the wave's raw count today.

| Wave | Area | Docs | Raw uses (expected drop) | New contracts |
|---|---|---|---|---|
| 0 | Modal box and alerts (`skin-arch`) | 7 | 73 | 5 ✓ + `Toast` |
| 1 | Settings and lists | 181 | 1,723 | 59 |
| 2 | Chat list, sidebar, empty-chat widgets | 49 | 1,015 | 15 |
| 3 | Chat | 188 | 1,988 | 25 |
| 4 | Profile and shared media | 40 | 568 | 4 |
| 5 | Calls and group calls | 19 | 421 | 6 |
| 6 | Stories | 26 | 544 | 5 |
| 7 | Gallery, media editors, players | 33 | 608 | 6 |
| 8 | Wallet | 46 | 854 | 5 |
| 9 | Stars, gifts, affiliate | 48 | 1,474 | 7 |
| 10 | Premium and boosts | 16 | 410 | 4 |
| 11 | Auth, passcode, recovery, payments | 24 | 417 | 2 |
| 12 | Mini apps, browser, Instant View, plugins | 32 | 695 | 2 |
| 13 | Everything else (AI, Studio, news, statistics, developer tools) | 75 | 2,087 | 1 |
| | **Total** | **784** | **12,877** | **147** |

### Definition of done, per wave
1. Every visual piece of the wave's screens comes from contracts: the wave's raw count is 0, and the wave is marked `"done": true` in `tools/lint-skin-coverage.waves.json` in the same change, so CI keeps it at 0.
2. Every contract the wave creates has its `contracts.json` entry and sample, and `skins/desktop-base` implements it when the desktop look differs. The built-in component already reads the desktop tokens and theme roles.
3. `tools/skins/verify` passes for every official skin and `builtin`: composition, contract checks, the skin×screen test matrix and goldens.
4. Built-in pixels are byte-identical: `loom shot --all` of every screen in the wave that has a mock, day and night, with the same SHA-256 before and after. A screen without a mock gets one in the wave.
5. `loom test` passes for the wave's screens. The wave's commits touch no file listed under "Avoid" while another agent owns it.

### Wave 0: modal box and alerts (done)
The five existing contracts are `ModalChromeHeader`, `ModalChromeFooter`, `AlertMessage`, `AlertOptions`, `AlertActions`. The second pass added `Toast`, `ToastBadge`, `PendingBadge`, `AlertPage`, `AlertTable`, `AlertTableRow` and `AlertDisclaimer`, all protected, and brought every `AlertsUI` document to zero raw uses. The wave is marked done, so CI keeps it at zero.

### Wave 1: settings and lists (181 documents, 1,723 raw)
- **Contracts (59):** the role primitives (4); navigation `Page`, `NavBar`, `NavBackButton`, `NavBarButton`, `TabStrip`, `SegmentedControl` (6); all of lists (12) and controls (14); feedback `Tooltip`, `ProgressBar`, `ProgressRing`, `Spinner`, `EmptyState`, `Skeleton`, `Badge`, `Counter`, `FieldError`, `Banner` (10); containers `ModalPage`, `Scrim`, `QrCard` (3); identity `Avatar`, `PeerTitle`, `PeerBadge`, `PeerStatus`, `EditablePhoto` (5); intro pages (3); `ThemeCard`, `ColorStrip` (2). Most are prelude components today: list them, write samples, replace styling parameters with roles and kinds.
- **Screens:** `SettingsUI` (not `developer.*`), `DataUsageUI`, `BusinessUI`, `ChannelSettingsUI`, `PeerModerationUI`, `InviteLinksUI`, `SelectPeersUI`, `ChatExportUI`, `InputDataUI`, and the settings, channel, community, calendar, translate and share screens of `FeatureScreensUI`. The highest counts are `settings.root` (89), `translate.modal` (76), `channel.visibility` (69). 61 documents have no raw uses.
- **Avoid:** `ui.menu`, `ui.copy.menu` and the prelude `Menu*` components (menus work), `app.tooltip` (tooltip work), `settings.skins` and the `Skin*.swift` files of `SettingsUI` (skin layer).
- **Second pass B (2026-12-17):** appearance, storage and network usage, passcode, sessions, member tags and the list wrappers moved onto contracts (`AccentSwatch`, `SkinThumbnail`, `UsagePie`, `PasswordStrengthMeter`, `RankPill` and others); the wave is at 228 raw in 55 documents. Left: native `TextField`, `TimePicker` and switch tints, the glass backings of the date and time pickers, and the screens another session converts (`channel.visibility`, `storage.medialist`, `settings.root`, `settings.selectcolor`, `settings.appupdate`, `settings.username`).

### Wave 2: chat list (49 documents, 1,015 raw)
- **Contracts (15):** the chat list family (`ChatListRow`, `UnreadBadge`, `FolderTabs`, `ChatListHeader`†, `ConnectingStatus`, `DownloadsCapsule`), `StoriesStrip`, `TabBar`†, `SidebarItem`, and the menu contracts `Popover`, `Menu`, `MenuRow`, `MenuPeerRow`, `MenuSliderRow`, `MenuSeparator` (taken from the prelude `Menu*` components after the menu migration).
- **Screens:** `ChatListUI`, `sidebar.*` and `widget.*` in `FeatureScreensUI`. The highest counts are `chatlist.list` (308), `chatlist.search` (167), `forum.sidebar.rows` (65). 12 documents have no raw uses.
- **Avoid:** `chatlist.header*` and `main.tabbar` (tab bar, `chatListButtons`, the skinned row height), `chatlist.row-fields` (typing indicators), `sidebar.*`, `forum.sidebar*` (sidebar work), `chatlist.row-menu` (menus).
- **Second pass B (2026-12-17):** the row marks (`ChatListStarBadge` … `ChatListTimerBadge` behind the `chatlist.row-marks` names), the empty-chat widgets (`WidgetCard`, `WidgetPill`), `MainWindowBackdrop`, the chat switcher, the connection and update pills and the search skeleton (`ShimmerScribble`, `ShimmerDisc`) are contracts; the wave is at 251 raw in 26 documents, most of them in `chatlist.list`, `chatlist.search`, `main.tabbar`, the headers and the sidebar.

### Wave 3: chat (188 documents, 1,988 raw)
- **Contracts (25):** the chat family (18: `BubbleFrame`, `BubbleMeta`, `ReplyHeader`, `ServiceMessage`, `DatePill`, `UnreadSeparator`, `ReactionChip`, `InlineButton`, `PollOption`, `ChatHeaderTitle`, `TypingIndicator`, `HeaderPanelStrip`†, `ComposerPanelStrip`†, `ComposerAccessory`, `ComposerButton`, `ScrollToBottom`, `ChatSearchBar`, `EmptyChat`), `DropZone`, `Quote`, `CodeBlock`, `MediaThumbnail`, `MediaBadge`, `VoiceWaveform`, `Wallpaper`.
- **Screens:** `ChatUI`, `ChatCompactRows`, `PreviewSenderUI`, `PollResultsUI`, the `EntertainmentUI` panel. The highest counts are `entertainment.emojies` (100), `chat.history.drawn.audio` (91), `chat.header.part.panels` (72). 92 documents have no raw uses.
- **Avoid:** `chat.header.part.panels`, `chat.header.part.panelcontent`, `chat.input.state*` and `chat.input` chrome (`skin-arch`), `chat.history.*` (chat animations and drawing batches), `chat.input.recording*` (recording panel), `chat.header.title.parts` (typing indicators), `*.menu` (menus). Move these last in the wave, after their owners land.
- **Status (second pass D, 2026-12-17):** 126 raw uses remain in 13 documents, and all of them belong to other work: the entertainment panel, `stickers.set` and `media.stickerpreview` (93, the entertainment branch), `chat.themeSelector` (13, moved by the verified-contracts session), `chat.header.part.panels` and `chat.header.part.search` (16, changed on beta since this pass), and `DrawnSelection` in `chat.history.drawn.interaction` (4, because a component there reorders the compiled string table of the drawn history). The wave stays `"done": false` until these land. Screens without a mock still need one before the wave is done. `ChatMessageContent` stays in wave 13, where beta moves it.

### Wave 4: profile (40 documents, 568 raw)
- **Contracts (4):** `AvatarStack`, `ProfileHeader`, `ProfileAction`, `PageDots`.
- **Screens:** `PeerInfoUI`, `PeerMediaUI`, `AvatarEditorUI`. The highest counts are `peer.info.card` (123), `peermedia.list` (66), `avatar.constructor` (51). 15 documents have no raw uses.
- **Avoid:** `peer.info.*` while the profile natives work runs; `peer.info.header` is drawn by its own documents since cf6a39f3b2.
- **Second pass B (2026-12-17):** groups in common and similar bots (`ProfileSurface`, `TintedDivider`), group members (`RankPill`), the secret key identicon and the video avatar editor (`VideoCropOutline`, `VideoFilmstrip`, `TrimHandle` and others) are on contracts; the wave is at 190 raw in 23 documents, most of them in `avatar.constructor`, `peer.info.*`, `peermedia.*` and `peerinfo.rating`.

### Wave 5: calls (19 documents, 421 raw)
- **Contracts (6):** the calls family.
- **Screens:** `CallsUI`, `GroupCallScreenUI`. The highest counts are `calls.groupcall` (196), `calls.groupsettings` (51), `calls.recent` (36). 3 documents have no raw uses.
- **Avoid:** nothing claimed today.

### Wave 6: stories (26 documents, 544 raw)
- **Contracts (5):** `StoryProgress`, `StoryHeader`, `StoryControls`, `StoryReplyBar`, `StoryViewerRow`; `StoriesStrip` comes from wave 2.
- **Screens:** `StoriesUI`. The highest counts are `stories.creation` (157), `stories.viewer.input` (67), `stories.viewer.chrome` (47). 6 documents have no raw uses.
- **Avoid:** nothing claimed today.

### Wave 7: gallery and media (33 documents, 608 raw)
- **Contracts (6):** `PlayerBar`, `SeekBar`, `VolumeControl`, `MediaCaption`, `MediaSpoiler`, `Toolbar`.
- **Screens:** `GalleryUI`, `ImageCanvasUI`, `ModelPreviewUI`, and the audio, media, location, wallpaper and recorder screens of `FeatureScreensUI`. The highest counts are `media.image_canvas` (119), `audio.profileplayer` (110), `gallery.video` (61). 5 documents have no raw uses.
- **Avoid:** `GalleryUI` while the gallery work runs.

### Wave 8: wallet (46 documents, 854 raw; protected)
- **Contracts (5):** the wallet family, `protected`, plus `protected` implementations of the shared contracts the wallet screens use.
- **Screens:** `WalletUI`. The highest counts are `wallet.home` (165), `wallet.card` (122), `wallet.collectible` (91). 16 documents have no raw uses.
- **Avoid:** nothing claimed today.

### Wave 9: stars and gifts (48 documents, 1,474 raw)
- **Contracts (7):** the stars and gifts family.
- **Screens:** `stars.*` and `affiliate.*` in `StarsUI`. The highest counts are `stars.gift.craft` (191), `stars.list` (118), `stars.gift.nft` (101). 11 documents have no raw uses.
- **Avoid:** nothing claimed today.

### Wave 10: premium and boosts (16 documents, 410 raw)
- **Contracts (4):** the premium family.
- **Screens:** `PremiumUI`, `premium*` in `StarsUI` and `EntertainmentUI`, `boost*` in `FeatureScreensUI`. The highest counts are `premium.features` (69), `boosts.overview` (66), `premium.boarding` (57). 6 documents have no raw uses.

### Wave 11: auth and locked screens (24 documents, 417 raw; protected; done)
- **Contracts (2):** `PhoneInput`, `QrLoginCard`; `CodeInput`, `TextInput` and `IntroHeader` get `protected` implementations.
- **Screens:** `AuthUI`, `passcode.*`, `recovery.*`, `payments.*`. The highest counts are `passcode.coldstart` (46), `recovery.window` (35), `auth.loginwidget` (35). 2 documents have no raw uses.
- **Rule:** these screens stay locked for imported skins; only official skins restyle them, through protected contracts.
- **Second pass C:** 94 raw down to 33. Protected `AuthNextButton`, `AuthPhotoPicker`, `FieldUnderline`, `ServicePill`, `HeroGlow` and `GlassStatusCard`, with the shared `GlassCircleButton` and `GlassTextButton`; text and code inputs go through the host-slot wrappers. Left: the login widget's account pill and code tiles, the update banner, the proxy button, both 4-point progress bars, the upgrade percent, and the payment photos and tip chips.
- **Third pass B (2026-12-17):** 31 raw down to 0, and the wave is marked done. Protected `AuthUpdateBar`, `AuthProxyButton`, `AuthAccountPill`, `AuthCodeTile`, `DatabaseUpgradeBar`, `DatabaseUpgradePercent`, `RecoveryProgress`, `InvoicePhoto` and `TipChip`, the data-ink `TintedSpinner`, `TintedLabel(smooth:)`, the card-bottom `Surface`, `PressRow` and the `TipAmountInput` host slot.

### Wave 12: mini apps and browser (32 documents, 695 raw; done)
- **Contracts (2):** `BrowserBar`, `MiniAppHeader`.
- **Screens:** `WebAppUI`, `InstantPageUI`, `LoomPlugins`. The highest counts are `instantPage.article` (127), `plugin.parts` (73), `instantPage.inline` (64). 7 documents have no raw uses.
- **Avoid:** `InstantPageUI` while the Instant View work runs.
- **Second pass C:** 402 raw down to 185. `WebAppUI`, `LoomPlugins` and `instantPage.instantView` have none left, through the browser, mini app, page find, plugin and progress contracts. Left: `instantPage.article` and `instantPage.inline`.
- **Third pass B (2026-12-17):** 129 raw down to 0, and the wave is marked done. The Instant View article draws through `ArticleBodyText`, `ArticleLine`, `ArticleListNumber`, `ArticleBullet`, `ArticleCodeLanguage`, `ArticleDetailsArrow`, `ArticlePressButton`, `ArticleMediaImage`, `ArticleMediaRing`, the audio contracts (`ArticleAudioToggle`, `ArticleAudioTitle`, `ArticleAudioProgress`, `ArticleAudioIdle`), the table contracts (`ArticleTableCellFrame`, `ArticleTableCorners`, `ArticleTableCellText`) and `ArticlePage`, with `InkRect`, `HitArea`, `ColorFill`, `Surface` and `PlainButton` for bars, hit targets and fills.

### Wave 13: everything else (75 documents, 2,087 raw)
- **Contracts (1):** `ChartCard` (`StatsChart`, revenue and boost charts).
- **Screens:** `AIAssistantUI`, `AssistantStudio`, `NewsUI`, `StatisticsUI`, `QrStudioUI`, `developer.*`. The highest counts are `developer.workspace` (643), `news.post` (201), `studio.bubble` (128). 25 documents have no raw uses.
- **Avoid:** `ai.sidebar*` (sidebar work), `ai.*.menu` (menus).
- **Third pass B (2026-12-17):** 298 raw down to 170. The editor and input ink layers, the inline sticker shimmer, the floating assistant, Loom Studio's panes and the plain fields of the developer workspace and Studio are on contracts (the editor family, `InkRect`, `InkPath`, `InkClip`, `StatusEmoji`, the assistant and studio families, `PlainTextInput`, `TintedMedia`, `SheetIconButton`). Left: `developer.workspace`, `qr.studio`, `ai.sidebar`, `chat.article.preview`, the News feed and the remaining statistics, chat presentation and HTML bubble pieces.

## 6. Order of work inside a wave

1. Freeze the contracts: entries, samples, desktop-base implementations where the look differs; the skin gate green with no screen changed.
2. Record built-in goldens of the wave's screens (`loom shot --all`, day and night).
3. Move screens one package at a time; each commit lowers `tools/lint-skin-coverage.baseline.json` and keeps the goldens byte-identical.
4. When the wave's count is 0, set `"done": true` for it and delete the prelude wrappers it left without callers.
