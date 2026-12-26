# Lockdown entry-point audit

Reference: `a27cd684f`. BASELINE means this entry point already had the corresponding Lockdown restriction in that revision. EXTENDED means the restriction was introduced by this working tree. Rows naming multiple entry points apply the listed class to each one; mixed paths are split below.

`LockdownMode.effectiveRule(for:scope:)` and `authorize(_:scope:confirm:blocked:completion:)` own the complete scope decision. BASELINE uses the effective category rule. EXTENDED uses the stored rule only when it is strictly stronger than the category default (`allow < ask < never`), otherwise it returns Allow. Missing, malformed and unsupported values use the default. OFF returns Allow for both scopes. Pending confirmations recheck the same scope. Callers retain the original ordinary confirmations and execution paths when the scoped rule allows.

| Category | Default | Base evidence |
| --- | --- | --- |
| Non-contact chats | Ask | `TelegramMediaUtils/LockdownChatConfirmation.swift`, normal cloud users |
| Bots | Allow | Base chat helper explicitly exempted bots |
| Media | Ask | `LockdownContentPolicy.restricts`, untrusted-media placeholders |
| Automatic media | Never | `ChatHistoryEntry`, automatic download and autoplay restrictions |
| Risky files | Ask | Risky fetch/download and Quick Look confirmations |
| Links | Ask | `InAppLinks.execute` / `confirmExternalLink`, browser clicked links |
| Mini apps | Ask | `BrowserStateContext.open`, sender-widget reveal |
| Web embeds | Allow | Base Instant View embeds remained enabled |
| Web payments | Never | Base payment-web controller blocked creation |
| Advanced web features | Never | Native WebKit Lockdown configuration |
| Rare image formats | Never | ImageIO allowlist |
| Destructive actions | Ask | Base `PeerHistoryAlerts.swift:34-39` and `ChatController.swift:6615` already used Lockdown drag confirmation |
| Assistant | Ask | Base assistant sanitization, permissions, harness sync and event restrictions |

Destructive actions and assistant retain Ask because both actually had Lockdown behavior in the reference revision. Categories whose default is Never have no stricter supported selection: their EXTENDED entry points therefore keep base behavior for every supported setting.

## Chat navigation

`authorizeLockdownChat` classifies contacts, bots and secret-chat users. Contacts, own account and non-user destinations are exempt. Bots always use EXTENDED because the base exempted them. Existing secret-chat IDs use EXTENDED because the base helper only checked cloud-user IDs. The navigation-only `confirmLockdownChatNavigation` looks for the chat in the open pages before calling the classifier; it never supplies the authorization for creating a secret chat. Share destination pipelines perform the same open-controller check.

| Class | Entry points | Boundary / source |
| --- | --- | --- |
| BASELINE | Central navigation, chat list, search, number-key shortcuts, normal cloud-user restored launch | `ApplicationContext.navigateToChat`, restored launch action |
| BASELINE | Notification chat actions; peer-info/open-peer interactions; existing agent open-chat/message-focus actions | `AppDelegate` notification chat route; `ChatInteractionPermissions`; existing `LocalAgentHooksInstall` navigator calls |
| BASELINE | Chat previews and Force Click | `ChatListRowItem.previewChat` |
| EXTENDED | Notification thread actions | `AppDelegate` thread push closure |
| EXTENDED | Existing secret-chat navigation and restored secret-chat launch | `LockdownChatConfirmation`, `ApplicationContext` scope-aware restoration |
| EXTENDED | New secret chat from the picker | `AccountContext`, authorize selected regular user before `createSecretChat` |
| EXTENDED | Both profile Start Secret Chat paths, including the ordinary secret-chat warning, creation and final push | `UserInfoEntries.startSecretChat`, authorization after ordinary warning and before creation; current-rule recheck before push |
| BASELINE | Chat-list Open in New Window | `ChatListUIHooksInstall.openPeerInNewWindow`; base called `confirmLockdownChat` before opening |
| EXTENDED | Other detached-window entry points; already-open detached window activation is exempt | `SupportAccountContext.openChat` |
| EXTENDED | Profile bot search and widget chat targets | `UserInfoEntries` |
| EXTENDED | Markdown/t.me/tg callback; inline-query switch recipient | `TelegramLinksHooksInstall`, `ChatInterfaceHooksInstall` |
| EXTENDED | Stars/gifts, message jump and open-if-not-current | `StarsHooksInstall` |
| EXTENDED | Entertainment/sticker links, both analytics variants | `EntertainmentUIHooksInstall` |
| EXTENDED | Similar-peer and groups-in-common suggestions, both variants | `SimilarPeersHooksInstall`, `GroupsInCommonHooksInstall` |
| EXTENDED | Gallery message/chat and caption target navigation | `GalleryWiring`; existing-current-chat branches remain direct |
| EXTENDED | Boost chat and gift-code message; statistics message, both variants | `BoostHooksInstall`, `GiftLinkModalController`, `StatisticsHooksInstall` |
| EXTENDED | Passkeys appeal/support; wallet chat and onramp callbacks | `PasskeysHooksInstall`, `WalletUIIntegration` |
| EXTENDED | Chat-list appeal/custom links and birthdays | `ChatListController`, `ChatListBirthdayItem` |
| EXTENDED | Terms proceed-bot; storage Show in Chat | `TermsModalController`, `StorageUsage_Block_MediaList` |
| EXTENDED | Settings support/search/logout destinations | `AccountViewController`, `SettingsSearchableItems`, `LogoutViewController` |
| EXTENDED | Reply/forward destination factories | `ShareModalController`; existing stack destination is exempt |
| EXTENDED | Agent resolved-link callback; wallet completion/support/business links | `LocalAgentHooksInstall`, `InAppLinks` navigation-only helper |

## Links

| Class | Entry points | Boundary / source |
| --- | --- | --- |
| BASELINE | App global URL hooks, external URLs/mailto/trusted domains, URL auth, executable t.me/tg deep links | `InAppLinks.execute`, `confirmExternalLink`; Allow retains ordinary link behavior |
| BASELINE | Message rich text, inline/reply markup URL and auth buttons, context menus, accessibility dispatch | `ChatInterfaceInteraction`, `ChatRichTextRowItem`, `InAppLinks` -> global executor |
| BASELINE | Peer links, Instant View article/context-menu/window links, automatic Instant View fallback | `PeerMediaWebpageRowContent`, `InstantPageViewController`, `InstantPageSelectText`, `InstantViewWindow`, `ChatInteractionPermissions` -> global executor |
| BASELINE | TON link executed through the app link dispatcher | `InAppLinks` calls `BrowserStateContext.open(... scope: .baseline)` once |
| BASELINE | Browser activated page links and TON popup link handling | `WebsiteSession` navigation delegate (`WebsiteLoomLibrary`) |
| BASELINE | Mini-app same-origin clicked links / open_link bridge | `WebpageModalController` or global executor |
| EXTENDED | Direct Instant View / TON browser opens, public add and popup/tab manager routes | `BrowserState`, `WebappBrowser`; internal confirmed insertion does not prompt again |
| EXTENDED | Browser typed address / origin navigation | `WebsiteSession.navigate("address")` (`WebsiteLoomLibrary`) |
| EXTENDED | Game clicked links; embedded-page clicked links; payment-web clicked links | `WebGameSession` (WebGameLoomLibrary), `InstantPageHostedEmbed`, `PaymentWebPage` (PaymentWebInteractionController) |
| EXTENDED | Chat HTML/widget and profile-widget external links, t.me/@id targets | `ChatHTMLRowItem`, `BotProfileWidgetRowItem`; base button confirmation remains at default, scoped rule rechecked after it |
| EXTENDED | Profile-widget privacy-policy URL menu | `PeerInfoController+BotProfileWidget`; original `NSWorkspace.open` at default/OFF |
| EXTENDED | Assistant provider URLs; crash website/App Store buttons | `AIAssistantSettingsController`, `CrashRecovery`; original `NSWorkspace.open` path at default/OFF |
| EXTENDED | HTML multiplayer watcher URLs; Voxel Clash external callback | `HTMLMultiplayerDemoClient`, `AppDelegate`; original HTTPS-only callback behavior retained |

Browser back, forward, reload and already-loaded history selection have no category gate. Copying/sending URL text does not execute it.

## Mini apps and widgets

| Class | Entry points | Boundary / source |
| --- | --- | --- |
| BASELINE | Chat-list/profile Open App, chat bot menu, inline/reply-markup web app, game callbacks and normal browser launch | `BrowserStateContext.open`: mainapp/webapp/simple/straight/game |
| BASELINE | Sender-provided Telegram widget message placeholder and explicit reveal | `ChatRowItem`, `LockdownWidgetRowItem` |
| BASELINE | Public widget data polling | `HTMLWidgetPublicData` |
| EXTENDED | Voxel Clash developer deep-link launch | `AppDelegate`: one miniApps authorization for the launch; no links prompt for the same launch |
| EXTENDED | Custom local-agent web widget and HTML-widget placeholder, pending load, resume, JS bridge and navigation | `ChatRowItem`, `ChatWebWidgetRowItem` |
| EXTENDED | Inline-bot widget previews | `ContextListRowItem` |
| EXTENDED | Bot-profile initial widget, explicit View Widget and host requests | `UserInfoEntries`, `PeerInfoController+BotProfileWidget`, `BotProfileWidgetRowItem` |
| EXTENDED | Message/profile/inline/share HTML sandbox host creation, measurement/prepared work and stop on policy change | `HTMLBubbleState` |
| EXTENDED | Browser share-message widget preview | `BrowserHooksInstall` |
| EXTENDED | Public direct mini-app/game add and popup/tab manager routes | `BrowserLinkManager.open`, `WebappBrowserController.add`; original insertion path at default/OFF |
| EXTENDED | Already-open mini-app JS bridge, navigation and late download-publication checks | `WebpageModalController`, miniApps rechecks; original riskyFiles download confirmation stays BASELINE |
| EXTENDED | New agent mini-app execution/control metadata and game-script admission | `LocalAgent` mini-app areas/permissions; `WebGameSession` (WebGameLoomLibrary) |

## Web and images

| Class | Entry points | Boundary / source |
| --- | --- | --- |
| EXTENDED | Instant View embed creation and navigation block | `InstantPageHostedEmbed`, webEmbeds (default Allow) |
| BASELINE | Payment-method / external-verification initial page loading | `PaymentWebLoomLibrary.make` (screen state) and `PaymentWebPage` init (no WKWebView under Never), webPayments |
| EXTENDED | Payment JS submission and navigation verification callbacks | `PaymentWebPage.handleScriptMessage` and `PaymentWebPage.decide`, webPayments |
| BASELINE | Native browser, mini-app, game, local-agent web-widget, embed and payment WebKit configurations | `LockdownMode.applyWebLockdown`, advancedWebFeatures |
| BASELINE | Reason shown for a browser tab, payment form or article embed that an engine without a locked-down mode keeps closed | `LockdownMode.blocksWebPages`, advancedWebFeatures |
| BASELINE | Startup/settings ImageIO allowlist and image service propagation | `LockdownImageIO`, `main.swift`, `LockdownSettingsController`, `ImageDecodeProtocol` / server |

The native image allowlist is process-sticky as in the base; changing to Allow after activation requires restart.

## Files and media

| Class | Entry points | Boundary / source |
| --- | --- | --- |
| BASELINE | Message risky-file fetch and incomplete risky context Save As download | `messageMediaFileInteractiveFetched`, `FileSaveActions` -> `confirmLockdownFileDownload` |
| BASELINE | Download staging / source-path choice, existing quarantine in downloaded copies | `DownloadedFilePaths`, existing file helpers |
| BASELINE | File bubble / shared-file row risky preview, open, Space/Quick Look and HTML-vs-blocked Finder route | `ChatFileContentView`, `PeerMediaFileRowContent`, `QuickLookPreview` |
| EXTENDED | Free-file interactive fetch | `FetchMediaUtils.freeMediaFileInteractiveFetched` |
| EXTENDED | Downloaded Save As/export, Finder reveal, save-panel recheck and temporary-copy refusal | `FileSaveActions`, `LockdownFileActions` |
| EXTENDED | Drag downloaded attachment to Finder and retry approval | `ChatMediaContentView` |
| EXTENDED | Gallery filtering, public gallery opens, neighboring renderers, copying, keyboard copy and Save As | `GalleryViewer`, `MGalleryGIFItem`, `MGalleryPhotoItem`, `MGalleryVideoItem`; incomplete Save As retains base download-status explanation |
| EXTENDED | Risky audio decoder admission/play/resume/next/previous/system keys; neighboring risky fetch | `AudioPlayerController`; callers attach file metadata in chat/inline/peer/Instant View audio wrappers |
| EXTENDED | View-once audio/video before opening/consuming/publishing | `SingleTimeMediaViewer` |
| EXTENDED | Assistant media downloads and final byte publication | `LocalAgentEngineService` |
| BASELINE | Mini-app file download confirmation | `WebpageModalController` -> riskyFiles; existing mini-app restriction retained |
| BASELINE | Untrusted-media placeholders for emoji, webpage previews, chat-list previews and stickers | `LockdownContentPolicy.restricts`, `ChatMessageItem`, `ChatListRowItem`, `StickerMediaContentView` |
| EXTENDED | Sticker explicit reveal confirmation | `LockdownMediaActions`, `StickerMediaContentView`, `LockdownStickerPlaceholderView`; base reveal was direct |

## Automatic media

| Class | Entry points | Boundary / source |
| --- | --- | --- |
| BASELINE | Automatic downloads with trusted-image exception | `AutomaticMediaDownloadAbility` |
| BASELINE | Chat fetch/autoplay, live photo and streaming preload, still autoplay settings | `ChatMediaContentView`, `ChatInteractiveContentView`, `ChatHistoryEntry` |
| EXTENDED | Cached animated-sticker, idle dice and slots loops | `MediaAnimatedStickerView`, `ChatDiceContentView`, `SlotsMediaContentView`; policies use `.onceEnd` when restricted rather than selecting `.loop` on both branches |
| EXTENDED | Gallery neighboring-video preload | `SVideoController` |
| EXTENDED | Audio neighboring-track prefetch | `AudioPlayerController` |
| EXTENDED | Story preload and preload cancellation | `StoryChatContent`, `StoryContentContext`, `ChatListController` |

## Destructive actions and assistant

| Class | Entry points | Boundary / source |
| --- | --- | --- |
| BASELINE | Ordinary cloud-message deletion: menu, selection, keyboard, editing-message deletion | `ChatController` normal deletion boundary -> `confirmLockdownDestructiveAction(scope: .baseline)` |
| BASELINE | Header/chat-list Clear History | `PeerHistoryAlerts.clearHistory` |
| EXTENDED | Admin delete/clear-author-history and community-ban warning | `DeleteGroupMessagesController`; `commit` rechecks current Never before subscribing or mutating; request signals are constructed earlier |
| EXTENDED | Gallery album/message deletion; shared-media selection/admin deletion and row/grid callers | `GalleryViewer`, `PeerMediaLoomLibrary`, `PeerMediaRowContent` |
| EXTENDED | Clear Scheduled Messages in chat/thread | `ChatController` |
| EXTENDED | Auto-remove settings Clear History | `AutoremoMessagesController` |
| EXTENDED | Chat-list/peer-info delete/leave and forum/saved-topic deletion | `LeaveChatActions`, including owner-leave continuation |
| EXTENDED | Block+Delete, Remove and Close, Report Spam and Close | `ChatController`; block/report without deletion retains base behavior |
| EXTENDED | Bulk inactive-channel leave, News/Chats removal | `InactiveChannelsController`, `NewsFeedModel` (`NewsFeedModel+Arguments` `makeArguments`), `ChatInputStateContainers` |
| EXTENDED | Agent destructive-tool/category metadata, delete/cancel subcommands and pending approvals | `LocalAgentPermissions`, `LocalAgentActions`, dispatcher params, groups/housekeeping actions; installed hook checks category scope plus assistant baseline once |
| BASELINE | Assistant tool permissions, batches, drafts, ordinary action confirmation, quiet/UI-control refusal | `LocalAgentPermissions`, dispatcher and `LocalAgentHooksInstall` |
| BASELINE | Assistant autonomous hooks, harness restriction sync and reply/widget/remote-image sanitization | `AIAssistantService`, `LocalAgentMessageHooks`, `AIAssistantLockdown` |

Calendar entries/message-range operations, recent-call history, assistant local-history clearing/deletion and other custom-chat local contents, local failed/unsent-message deletion and upload cancellation (`ChatRowItem`, `ChatMediaContentView`, `PeerMediaFileRowContent`), agent `clear_call_history`, already-open-chat navigation and automatic cache/temporary-resource cleanup have no newly added destructive/chat gates.

## Verification

The supplied `tc.sh` / `TC_DERIVED` invocation is used for every changed package module, with separate task-owned `TMPDIR` directories and emitted dependency modules. TGUIKit stores its source files directly in `Sources`, so its check uses that actual source directory. All 28 module checks passed: AIAssistantUI, AlertsUI, AudioPlayerCore, AuthUI, BoostUI, CalendarUI, CallsUI, ChatHistoryModel, ChatListUI, ChatUI, CrashRecoveryUI, DataUsageUI, GalleryUI, HTMLBubbles, InactiveChannelsUI, InstantPageUI, LocalAgent, LockdownMode, NewsUI, PaymentsUI, PeerInfoUI, PeerMediaUI, SettingsUI, ShareUI, StoriesUI, TGUIKit, TelegramMediaUtils and WebAppUI. ChatUI and PeerMediaUI were rechecked after restoring local cleanup operations. CalendarUI and CallsUI were checked despite their sources being restored to the base. All 20 changed app Swift files passed syntax parsing. The three missing PeerInfo source symlink targets were temporarily resolved from the matching `c070fd795` shared checkout for checking, then removed.

| Regression suite | Result |
| --- | --- |
| LockdownMode Swift tests | 15 passed: defaults, every supported rule, baseline/extended strictness, invalid/missing storage, OFF and pending-policy changes |
| `tools/tests/lockdown-files/run.py` | 18 passed: default/OFF export behavior, strict Never, pending changes, MIME disguise, actual Quick Look content-mismatch/Finder authorization and real drag publication |
| `tools/tests/audio-playback-session/run.py` | 39 passed: default/OFF decoder and preload behavior, strict Never, resume and stale approval ownership |
| `tools/tests/local-agent-passcode/run.py` | 24 passed in both debug and release: passcode and category/pending-policy boundaries |
| `tools/tests/lockdown-categories/run.py` | 15 passed: assistant/mini-app metadata, browser controls/defaults, single authorization and actual provider-link OFF/default/strict behavior |
| `tools/tests/lockdown-web/run.py` | 12 passed: actual widget button confirmation at default, strict Never/pending changes, profile/HTML defaults and payment callbacks using EXTENDED scope |
| `tools/tests/lockdown-navigation/run.py` | 28 navigation/single-action checks; 6 actual Secret Chat tests; 2 animation-selector tests; 4 full Gallery Save As tests passed |

`git diff --check` passed, including a separate whitespace check of all 21 untracked files. Type-check logs and summary are in `/private/tmp/lockdown-round2-tc-nuaceqmn/logs`.

The focused harnesses compile production functions with lightweight framework adapters; they do not replace source-module checks. The compact-row XCTest assertions now check 30-point height, compact mode and reduced width; the full UI-linked XCTest suite was not run. No application build was run and no commits were created.
