# TelegramEngine API in Loom

This file is about 350 KB. Search it instead of reading it: `loom docs search "<english words>"` (for example `loom docs search "unread mentions"`) returns the best sections with their ids, and `loom docs docs/loom/engine/telegram-api/<section>` prints one section. Add-on agents get the same reads and confirmed writes, generated from the declarations, through `addon_capabilities(query:)` and `addon_capabilities(id: "telegram.chats.list")`.

```loom
import telegram

state peerId = nil
state chats = nil from telegram.chats.filtered(filter: "unread", count: 30)
state messages = [] from telegram.chats.lastMessages(peerId: peerId, count: 20)
state ev = nil from telegram.events.onNewMessage(filter: "mentions", peerId: peerId)
state stats = nil from telegram.analytics.messageStats(peerId: peerId, maxMessages: 2000, topWordsLimit: 20)
state ranked = nil from telegram.search.ranked(query: "release", count: 20)
state tree = nil from telegram.messages.threadTree(peerId: peerId, rootMessageId: "message:2:42:0:7", maxDepth: 4, maxNodes: 100)
```

This inventory covers explicitly public functions in the authorized and unauthorized engine façades, plus Round 3 event streams, app-confirmed write operations, off-main power queries, shared subscriptions, and incremental list updates (**247 functions total: 216 sources + 31 confirmed async writes**). The checked-in inventory uses the TelegramEngine sources pinned by this repository's `submodules/telegram-ios` gitlink.

The classification is conservative. Every read and event source is strictly read-only and non-sensitive; every write operation (`telegram.write.*`) requires explicit user approval in an app-rendered confirmation sheet (`trust: .app`) and a write permission (`messages.write`, `chats.write`, `contacts.write` or a narrower grant such as `drafts.write`, `messages.markRead` or `chats.mute`). Plugins remain untrusted `.loom` source only (no external `.loomb` bytecode), and nothing reaches native code, local files, or processes. Secret-chat peers and message namespaces, phone numbers, raw media bytes, file paths, access hashes, wallet/TON keys, payment forms, billing credentials, and gift ownership blockchain addresses are never exposed. Message text remains gated behind `messages.read` (never leaked into `chats.read`). Statistics endpoints (`stats.read`) are gated on `CachedChannelData.flags.contains(.canViewStats)` before constructing any stats context.

## Backends

`LoomTelegramAPI` (depends only on `LoomCore`) is the data layer for every Loom document. It owns the function names, argument checks, records, ids, errors, permissions, paging and rate limits, and it never imports TelegramCore, Postbox or TDLib. A backend implements its protocols; the app installs one at launch.

| Protocol | Serves | TelegramCore implementation (`packages/TelegramCoreBackend`) |
|---|---|---|
| `TelegramReadBackend`, `TelegramIncrementalBackend` | `telegram.*` reads and events for add-ons, gated by read permissions | `LoomTelegramEngineReadBackend` (`LoomTelegramReadBackend*.swift`, the generated switch included) |
| `TelegramWriteBackend` | `telegram.write.*`, each confirmed by the user through `TelegramWriteConfirmer` before it runs | `LoomTelegramEngineWriteBackend` |
| `LoomAppDataBackend` | the first-party screen layer: `account.*`, `peers.*`, `chats.*`, `contacts.*`, `messages.get`, `settings.*`, `app.*` reads, actions and writes ([app-data.md](../../docs/loom/screens/app-data.md)), at `app` trust only | `LoomAppDataAccountBackend`, `LoomAppDataAppBackend` |

`TelegramCoreBackend` is the only package that imports TelegramCore or Postbox for the API. Its target `TelegramEngineBackend` holds the engine reads and writes, imports no UI and compiles for Linux, so `tools/portable-client` links it. The target `TelegramCoreBackend` adds the Mac app's side with the wallet and the assistant. App-only facts (avatars, hidden chats visibility, rich-text entity parsing, navigation, the share sheet) reach it through `LoomAppDataAccountHooks`, filled in by `AccountContext.makeLoomAppData()`. The plugin composer (`LoomPluginComposerBackend`) stays in the app because it implements a `LoomPlugins` protocol. The mocks (`TelegramReadMockBackend`, `TelegramMockEngine`, the `FakeBackend` in `LoomAppDataTests`) implement the same protocols and are how the API is tested without an account.

**Contract for any backend.**
- Ids are opaque strings to documents, and a backend must round-trip the ones it hands out. The add-on API shapes them by protocol concepts: `peer:<kind>:<id>` with kind 0 user, 1 basic group, 2 channel or supergroup (secret chats are refused by the API); `message:<peerKind>:<peerId>:<namespace>:<id>` with namespace 0 for server messages and a 32-bit server message id; `media:<namespace>:<id>`. The screen layer uses one decimal int64 per peer and the 32-bit server message id. A backend whose own ids differ maps them in both directions.
- Times are Unix seconds, counts are ints, text is plain strings with entity records `{type, offset, length, …}` in UTF-16 units.
- Reads deliver on any queue; the library hops to the main queue, coalesces and rate-limits. A cancelled read must stop its work. Hidden chats are filtered by the backend before records leave it (`TelegramReadVisibility`, `LoomAppDataAccountHooks.visibility`).
- Writes answer once: `call.reply(value)` or `call.fail(code)`, with short codes (`invalid`, `hidden`, `failed`, `unsupported`). The protocol extension fails every write a backend does not implement with `unsupported`, so a partial backend is safe.
- Errors are `TelegramAPIError` codes for add-ons, never engine error types.

**A TDLib backend** implements the same three protocols over `td_json_client`. The main reads map as follows:

| Read | TelegramCore today | TDLib |
|---|---|---|
| Connection and desktop updates (`account.connection`, `app.update`, `app.installUpdateWithNotes`) | Network state and account synchronization, desktop updater or App Store | `updateConnectionState` and the host updater |
| URL helpers and clipboard link (`app.urlDecode`, `app.urlNormalize`, `app.urlAuthority`, `app.urlDetect`, `app.clipboardURL`, `ui.checkSecret`) | Local Foundation URL parsing, link detector, pasteboard and host secret-field check | Local platform helpers, no TDLib call |
| Group sticker and emoji packs (`stickers.groupPack`, `stickers.pack`, `stickers.resolve`, `stickers.searchEmojiPacks`, `stickers.setGroupPack`, `stickers.previewEmojiPack`) | `peerSpecificStickerPack`, `loadedStickerPack`, `searchEmojiSetsRemotely`, `updateGroupSpecificStickerset`, preview modal | `getSupergroupFullInfo`, `getStickerSet`, `searchStickerSet`, `searchStickerSets`, `setSupergroupStickerSet` |
| Call feedback and live streaming (`calls.rate`, `rtmp.credentials`, `rtmp.credential`) | `rateCall`, optional feedback message and log, `getGroupCallStreamCredentials` without revocation | `sendCallRating`, `sendCallDebugInformation`, `getVideoChatRtmpUrl` with the existing key |
| Saved animations and GIF search (`gifs.saved`, `restriction`, `search`, `cancelSearch`, `setSaved`) | Live saved GIFs, scoped chat permission, paged `searchGifs`, `addSavedGif` and `removeSavedGif` | `getSavedAnimations`, `updateSavedAnimations`, `getChat`, `getInlineQueryResults` (discard cancelled replies), `addSavedAnimation`, `removeSavedAnimation` |
| Sticker sets (`stickers.loadSets`, `setContents`, `install`, `rename`, `deletePack`, `editFile`, `deleteFile`, `moveFile`, `chats.composer`) | Scoped loaded sets, creator edits, sticker uploads and focused chat | `getStickerSet`, `searchStickerSet`, `changeStickerSet`, `setStickerSetTitle`, `deleteStickerSet`, `addStickerToSet`, `replaceStickerInSet`, `removeStickerFromSet`, `setStickerPositionInSet`, `getChat` and local composer state |
| Emoji collections (`stickers.emojiCatalog`, `clearReactions`, `setFocusEmoji`, `emojiStatus.chooseMedia`, `emojiStatus.copyEmoji`) | Raw emoji sets, reaction and status lists, collectible statuses and timed selections; the document derives sections and tabs | `getInstalledStickerSets`, `getTrendingStickerSets`, `getRecentEmojiStatuses`, `getUpgradedGiftEmojiStatuses`, `getEmojiCategories`, `searchEmojis`, `clearRecentReactions`. Selection, clipboard and Focus are local. |
| Sticker browser (`stickers.grid`, `featuredState`, `categories`, `search`, `cancelSearch`, `retainSearch`, `installSet`, `clearRecent`, `removeRecent`, `addFavorite`, `removeFavorite`, `chats.stickerRestriction`) | Cached installed pages, featured updates, chat sets, category and keyword results, scoped media and edits | `getInstalledStickerSets`, `getStickerSet`, `getTrendingStickerSets`, `getEmojiCategories`, `getChat`, `getSupergroupFullInfo`, `searchInstalledStickerSets`, `searchStickerSets`, `searchStickers`, `changeStickerSet`, `clearRecentStickers`, `removeRecentSticker`, `addFavoriteSticker`, `removeFavoriteSticker`. Retention and cancellation are local. |
| `account.contactLink`, `account.nonContactFee`, `account.exportMessageLink` | Live contact URL with expiry and bounded retry, non-contact star price, temporary and permanent fee exemptions with revocation | `createContactToken`, `getNewChatPrivacySettings`. No TDLib equivalent for exporting fee exemptions. |
| `peers.shareStyle`, `peers.stageShareStyle`, `peers.saveShareStyle` | Live sharing theme, emoji and collectible media, backdrop colors and pending changes. Paged collectibles use `gifts.inventory`. | Staging is local. No direct TDLib share-theme equivalent. Use `getReceivedGifts` and `getCustomEmojiStickers` for artwork. |
| `messages.attachmentDraft`, `messages.prepareAttachments`, `messages.sendAttachments` | Scoped editable attachments, caption and album preparation (local setting `media.group_attachments`), source validation, payment and delivery callbacks | Native file generation, `sendMessage`, `sendMessageAlbum`, `messageSendOptions` and `messageSchedulingState`. |
| `account.setEmojiStatus` | Set the account status from a custom emoji in the active picker and report success to the supplied event. | `setEmojiStatus` |
| `stickers.emojiWindow`, `emojiKeywords`, `emojiFound`, `moreEmoji`, `setSkinTone`, `forgetEmoji`, `forgetAnimatedEmoji` | Raw emoji packs, recents, reactions, statuses, categories and message effects, keyword lookup, and local and paged remote matches; the document derives sections, tabs and search states. Uses existing set installation, removal, order and reaction actions. | `getInstalledStickerSets`, `getTrendingStickerSets`, `getStickerSet`, `getEmojiCategories`, `getAvailableMessageEffects`, `getSupergroupFullInfo`, `searchCustomEmoji`. Skin tones and recent emoji are local preferences. |
| `chats.dialogRows`, `chats.pageDialogs`, `chats.movePinned` | Live list window with header, pins and regular dialogs. Paging preserves the visible anchor. Moves use the current forum, chat list or folder. | `loadChats`, `getChats`, `updateChatPosition`, `setPinnedChats`, `setPinnedForumTopics` |
| Animated emoji by text (`stickers.animatedEmoji`) | `loadedStickerPack(.animatedEmoji)` | `getAnimatedEmoji` |
| Default status and topic emoji (`stickers.statusEmoji`, `stickers.topicEmoji`) | `loadedStickerPack(.iconStatusEmoji)`, `loadedStickerPack(.iconTopicEmoji)` | `getDefaultEmojiStatuses`, `getForumTopicDefaultIcons` |
| Poll vote timeline (`messages.pollTimeline`, `messages.loadPollTimeline`) | `PollStatsContext.state`, `loadVotesGraph` | `getPollStatistics`, `getStatisticalGraph` for the deferred graph |
| Conference links (`calls.joinConference`, `calls.revokeConferenceLink`) | `getCurrentGroupCall` then native join, `revokeConferenceInviteLink` | `getGroupCall` and `joinGroupCall`, refresh the invite with `getGroupCallInviteLink` (revocation needs backend support) |
| Call identities (`calls.displayAs`) | `cachedGroupCallDisplayAsAvailablePeers` and live account and chat peers | `getVideoChatAvailableParticipants`, `getMe`, `getChat` |
| Poll answers (`messages.pollVoters`, `messages.loadPollVoters`, `messages.copyPollText`) | `pollResults` with per-option paging, peer and message copy protection | `getPollVoters` per option, `getMessageProperties` before local rich-text copy |
| Peer suggestions and common groups (`peers.recommendedBots`, `peers.recommendedChannels`, `peers.groupsInCommon`, `peers.loadCommonGroups`) | `recommendedBots`, `recommendedChannels`, `GroupsInCommonContext` with visibility filtering | `getBotSimilarBots`, `getChatSimilarChats`, `getGroupsInCommon` |
| Call history (`calls.recent`, `calls.deleteRecent`, `calls.redial`, `calls.newConference`) | `callList`, `deleteMessagesInteractively`, `joinCallInvitationInformation`, `createConferenceCall` | `searchCallMessages`, `deleteMessages`, `createCall`, `createGroupCall` |
| AI providers (`agents.providers`, `agents.connect`) | `agent.settingsContext`, `connect` | No TDLib equivalent in the current catalog |
| AI model catalog and settings (`agents.configuration`, `agents.models`, `agents.configure`) | `AgentSettingsContext.state`, `models`, `setModel`, `setEffort` | No TDLib equivalent in the current catalog |
| Instant View font (`articles.serif`, `articles.setSerif`) | `ivAppearance`, `updateInstantViewAppearanceSettingsInteractively` | Local account preference, no TDLib request |
| Checklist edits and additions (`messages.updateChecklist`) | `pendingUpdateMessageManager.add`, `appendTodoMessageItems` | `editMessageChecklist`, `addChecklistTasks` |
| Album selection (`stories.albumItems`, `loadAlbumItems`, `retryAlbumItems`, `selectAlbumItems`) | `PeerStoryListContext.state`, `loadMore`, active album callback | `getChatPostedToChatPageStories`, `getStoryAlbumStories`, `addStoryAlbumStories`, `removeStoryAlbumStories` |
| Story search (`stories.searchItems`, `stories.loadSearchItems`) | `SearchStoryListContext.state` and `loadMore` | `searchPublicStoriesByTag`, `searchPublicStoriesByLocation`, `searchPublicStoriesByVenue` |
| Saved and shared music, inline search (`messages.audioTracks`, `searchAudio`, `loadAudio`) | `ProfileSavedMusicContext`, `searchMessages`, `resolvePeerByName`, `requestChatContextResults` | `getUserProfileAudios`, `searchMessages` with `searchMessagesFilterAudio`, `searchPublicChat` and `getInlineQueryResults` |
| Game message and score (`messages.game`, `shareGameScore`) | `Messages.Message` and `forwardGameWithScore` | `getMessage`. `forwardMessages` has no explicit game score flag. |
| Unauthorized sign-in (`auth.state`, `auth.step`, `auth.sendCode`, `auth.submitSecret`, `auth.submitEmail`, `auth.forgotPassword`, `auth.submitSignup`, `auth.performAccountReset`, `auth.applyLanguage`, `auth.useQr`, `auth.cancelQr`, `auth.passkey`, `app.activate`) | `UnauthorizedAccountState`, `sendAuthorizationCode`, `authorizeWithCode`, `authorizeWithPassword`, `exportAuthTransferToken`, `sendLoginEmailCode`, `verifyLoginEmailSetup`, `requestTwoStepVerificationPasswordRecoveryCode`, `performPasswordRecovery`, `signUpWithName`, `performAccountReset`, `authorizeWithPasskey`, `downloadAndApplyLocalization`, `getCountriesList` | `updateAuthorizationState`, `setAuthenticationPhoneNumber`, `checkAuthenticationCode`, `checkAuthenticationEmailCode`, `setAuthenticationEmailAddress`, `checkAuthenticationPassword`, `requestAuthenticationPasswordRecovery`, `recoverAuthenticationPassword`, `registerUser`, `requestQrCodeAuthentication`, `deleteAccount`, `getCountries` and local app activation |
| Login widget confirmation (`loginWidget.accounts`, `loginWidget.emoji`, `loginWidget.chooseAccount`, `loginWidget.refresh`, `loginWidget.verify`, `loginWidget.accept`, `loginWidget.decline`) | `activeAccountsWithInfo`, animated emoji lookup, `requestMessageActionUrlAuth`, `checkUrlAuthMatchCode`, `acceptMessageActionUrlAuth`, `declineUrlAuth` | `getExternalLinkInfo`, `getExternalLink`, `checkLoginUrl` / `acceptLoginUrl`, `getAnimatedEmoji` and local account chooser |
| Browser login (`messages.authorizeLink`) | `requestMessageActionUrlAuth` for the active page origin | `getExternalLinkInfo` and `getExternalLink`. The host must still check the requesting document and origin. |
| Story viewers (`stories.viewerStats`, `viewers`, `loadViewers`, `updateViewer`) | `storyViewList`, peer data, blocked lists and `deleteContactPeerInteractively` | `getStoryInteractions`, `setMessageSenderBlockList` with `blockListStories` or `blockListMain`, `removeContacts` |
| Active group call (`calls.groupSettings`, `groupCaptions` and edits, `rtmp.groupCredentials` and `revokeGroupKey`) | Live call state, peer subscriptions, `getGroupCallStreamCredentials` and local device settings | `getGroupCall`, `setVideoChatTitle`, `joinVideoChat`, `toggleGroupCallAreMessagesAllowed`, `toggleVideoChatMuteNewParticipants`, `startGroupCallRecording`, `endGroupCallRecording`, `revokeGroupCallInviteLink`, `endGroupCall`, `getVideoChatRtmpUrl`, `replaceVideoChatRtmpUrl`. Audio and captions stay local. |
| Profile members (`peers.memberList`, `loadMoreMembers`, `refreshMemberStories`, `removeMember`) | Live group participants and channel member pages, activity, story statistics, member removal and channel bans | `getBasicGroupFullInfo`, `getSupergroupMembers`, `updateChatAction`, `getPeerActiveStories`, `setChatMemberStatus`, `banChatMember` |
| Link preview (`messages.linkAddress`, `messages.linkPreview`) | Link normalization, debounced `webpagePreview`, thumbnail after the initial result | Local validation, `getLinkPreview` and `downloadFile` |
| Capture defaults (`calls.captureDefaults`, `calls.setCaptureSource`, `calls.setCaptureMicrophone`) | Device preferences for camera, screen and microphone | Local device preferences, no TDLib method |
| Video message recorder (`videoRecorder.*`) | Scoped local camera capture, preview playback and submission session | Local hardware capture session, no TDLib method |
| Custom emoji (`stickers.inlineEmoji`) | `resolveInlineStickers`, resolved document ID or nil | `getCustomEmojiStickers` |
| Stars balance (`account.stars`) | Stars context state, optional forced refresh | `getStarTransactions` and `updateOwnedStarCount` |
| Call hardware (`calls.devices`, `inputLevel`, `setDevice`, `requestAccess`) | Live audio and capture device IDs, input meter, permissions and `voiceCallSettings` | Local hardware and preferences, no TDLib method |
| Story posting and privacy (`stories.postPreferences`, `postingAccount`, `audienceNames`, `albums`, `savePostPreferences`, `checkSender`, `showSenderBoost`, `blockedAudience`, `saveAudience`, `post`, `cancelPost`) | Scoped draft, account preferences, peer subscriptions, story albums, close friends, paged story blocks, boost status and story uploads | Local drafts, `getChatsToSendStories`, `getStoryAlbums`, `canSendStory`, `getChatBoostStatus`, `getBlockedMessageSenders`, `setBlockedMessageSenders`, `setCloseFriends`, `setStoryPrivacySettings`, `sendStory` |
| Poll composer (messages.pollPreset, pollAttachments, uploadPollMedia, removePollMedia, rewritePoll, cancelPollRewrite, sendPoll, addPollOption) | Chat-scoped draft, standalone uploads with progress, optional rewrite and chat send or append | Local drafts, preliminaryUploadFile, cancelPreliminaryUploadFile, sendMessage with inputMessagePoll, addPollOption |
| Story media (stories.mediaPanel, mediaBar, mediaAlbums, mediaGrid, mediaPending, mediaSetPinned, mediaArchiveSelected, mediaPrepareDeleteStories, mediaDeleteStories, mediaPrepareDelete, mediaDeleteAlbum, mediaReorderAlbums, mediaLoadMore, mediaStoryAction) | Shared selection and album session, paged lists, pin, archive and deletion with confirmation generations | getChatPostedToChatPageStories, getChatArchivedStories, getStoryAlbums, getStoryAlbumStories, setChatPinnedStories, toggleStoryIsPostedToChatPage, deleteStory, postStoryAlbum, editStoryAlbumName, addStoryAlbumStories, removeStoryAlbumStories, deleteStoryAlbum, reorderStoryAlbums |
| Shared attachments (media.shared, sensitivity, page, fetch, cancel, enableSensitive, save) | Live chat history, media search, file and pending upload status, automatic downloads, unsent cancellation, sensitive content and quality selection | searchChatMessages, getChatHistory, updateFile, downloadFile, cancelDownloadFile, deleteMessages, getAutoDownloadSettingsPresets, getOption and setOption for sensitive content, local file export |
| Sponsored history (`sponsoredHistory`, `LoomSponsoredActions`) | Shared live feed, placement interval, sponsor preloading, impressions, opens and removal for the timeline and header | `getChatSponsoredMessages`, `viewMessages`, `clickChatSponsoredMessage` and local dismissal |
| Inline bot pages (`LoomInlineResults.request`) | Streams result IDs and a query-scoped continuation. The composer keeps the opaque attachment for previews and sending. | `getInlineQueryResults` |
| Bound drafts (`messages.prepareDraft`, `messages.commitDraft`) | One-use document snapshots and native message refetch, enqueue and scheduled edits. Rich content stays in the attached editor. | `getMessage`, `sendMessage`, `editMessageText`, `editMessageSchedulingState` |
| Visible transfers (`media.transferStatus`, `media.fetch`, `media.cancel`, `app.playMedia(session, key)`) | Resource state, progress and last transition for currently visible keys. Playback requires a matching bound resource. | `updateFile`, `downloadFile`, `cancelDownloadFile` and native playback |
| Bound media (`messages.mediaInfo`, `messages.mediaExists`, `messages.consumeMedia`, `app.playbackState("media")`, `app.playMedia`, `app.stopMedia`, `app.releaseMedia`, `app.dissolveMedia`) | Attachment metadata, live message presence, authorized consumption, native file subscription and playback events scoped to one player | `getMessage`, `updateDeleteMessages`, `openMessageContent`, `updateFile` and native playback |
| Sponsored messages (`messages.reportSponsored`, `messages.setSponsoredEnabled`) | `messages.reportAdMessage`, `accountData.updateAdMessagesEnabled` | `reportChatSponsoredMessage`, `toggleHasSponsoredMessagesEnabled` |
| Mini App tabs (`webApps.tabs`, `webApps.launch`, `webApps.findResult`) | `requestMainWebView`, `requestWebView`, `requestSimpleWebView`, `getAttachMenuBot`, `BotAppSettings` | `getMainWebApp`, `openWebApp`, `getWebAppUrl`, `getAttachmentMenuBot`, `getUserFullInfo` plus local tab and search state |
| Profile media (`media.profile`, `media.setMainTab`) | Peer view, story lists, saved messages, message counts and selection, recommendations, `ProfileMainTab`, `setMainProfileTab` | `getChatMessageCount`, `getMessages`, `getChatPostedToChatPageStories`, `getGroupsInCommon`, `getChatSimilarChats`, `getBotSimilarBots`, `setMainProfileTab`, `setSupergroupMainProfileTab` |
| Group call (`calls.room`, `calls.levels`, `calls.connection`, participant and recording actions) | Call session, peer and invitation updates, member removal | `getGroupCall`, `updateGroupCallParticipant`, `loadGroupCallParticipants`, `toggleGroupCallParticipantIsMuted`, `setGroupCallParticipantVolumeLevel`, `banChatMember` and local audio levels |
| Instant View article (`articles.document`, `tables`, `audio`, `mediaStatus`) | Actualized page, appearance, cached reading state and media updates for one article | `getWebPageInstantView` and `updateFile` with local reading state and playback |
| Mini App page (`webApps.page` and scoped requests) | Bot biometrics, device storage, attachment status, requested peers, messaging permissions, contact sharing, custom methods, data replies and age verification. One-use requests keep credentials outside Loom | `getAttachmentMenuBot`, `canBotSendMessages`, `allowBotToSendMessages`, `sendWebAppCustomRequest`, `sendWebAppData`, `sendMessage`, `shareChatWithBot` and local device policy |
| Story editor (`stories.composer`, `stories.mentionPeers`) | Local camera and draft bindings, recent peers and local contact search filtered by visibility | Local editor, `searchChats` and `searchContacts` |
| Story playback and viewer requests (`stories.viewer`, `stories.viewer*`) | Resolve a cached or refreshed story, preload viewers, check message and peer, export link, delete, toggle profile, react, activate stealth, archive and log a post open | `getStory`, `getStoryInteractions`, `getMessage`, `getChat`, `getInternalLink` with `internalLinkTypeStory`, `deleteStory`, `toggleStoryIsPostedToChatPage`, `setStoryReaction`, `activateStoryStealthMode`, `setChatActiveStoriesList`, local analytics |
| Poll and saved histories (`peerMediaPolls.*`, `peerMediaSavedMessages.*`) | Per-screen chat rows, bidirectional paging, peer and wallpaper, refresh saved tags, scoped search, vote, retract, stop and reveal | `searchChatMessages` with `searchMessagesFilterPoll`, `getSavedMessagesTopicHistory`, `getChat`, `getSavedMessagesTags`, `searchSavedMessages`, `setPollAnswer`, `getMessage`, `stopPoll`, local reveal |
| Active chat send permission (`chats.canSend`) | Selected peer and live thread data with chat permission checks | `getChat`, `getChatMember`, `getForumTopic` and their updates |
| Chat list (`chats.list`, `chats.page`, `telegram.chats.list`) | `viewTracker.tailChatListView` | `loadChats` + `updateNewChat`/`updateChatPosition`, `getChats` |
| Chat history (`messages.history`, `telegram.messages.history`, `around`, `forDay`) | `aroundMessageHistoryViewForLocation` | `getChatHistory`, `getChatMessageByDate`, `updateNewMessage`/`updateDeleteMessages` |
| Peer (`peers.peer`, `peers.snapshot`, `account.me`, `account.isPremium`, `telegram.profile.*`) | `EngineData.Item.Peer.Peer`, `Presence` | `getUser`/`getChat` + `updateUser`, `updateUserStatus`; `getMe` |
| Secret chats, usernames (`peers.secretChat`, `peers.usernames`) | `Peer.Peer` (`TelegramSecretChat.regularPeerId`, `usernames`), `SecretChatKeyFingerprint` | `getSecretChat` (`user_id`, `key_hash`), `usernames` of `user`/`supergroup` |
| Blocked peers (`peers.blocked`, `peers.setBlocked`) | `BlockedPeersContext` state, loadMore, add and remove | `getBlockedMessageSenders`, `setMessageSenderBlockList` |
| Group moderation (`peers.moderation`, `peers.restricted`) | Peer, cached data, app limits and the live restricted member list | `getChat`, `getSupergroupFullInfo`, `getSupergroupMembers` with `supergroupMembersFilterRestricted` |
| Group permission updates (`peers.setDefaultRights`, `peers.setMemberRights`, `peers.setSlowMode`, `peers.setBoostsToUnrestrict`, `peers.setPaidMessagePrice`) | Update default or member banned rights, slow mode, boosts or paid messages | `setChatPermissions`, `setChatMemberStatus`, `setChatSlowModeDelay`, `setSupergroupUnrestrictBoostCount`, `setChatPaidMessageStarCount`. Upgrade basic groups first for per-member rights and slow mode |
| Chat permissions (`peers.permissions`) | `Peer.Peer` (`defaultBannedRights`) | `getChat` (`chat.permissions`) |
| New member history (`peers.historyVisibility`, `peers.setHistoryVisible`, `peers.unlinkDiscussion`) | `loomProfileView`, `updateChannelHistoryAvailabilitySettingsInteractively`, `updateGroupDiscussionForChannel` | `getSupergroupFullInfo`, `toggleSupergroupIsAllHistoryAvailable`, `setChatDiscussionGroup` |
| Channel discussion setup (`peers.discussionCandidates`, `peers.discussionLink`, `peers.setDiscussionLink`, `peers.createDiscussionGroup`) | `availableGroupsForChannelDiscussion`, `loomProfileView`, `convertGroupToSupergroup`, `updateChannelHistoryAvailabilitySettingsInteractively`, `updateGroupDiscussionForChannel`, supergroup creation flow | `getSuitableDiscussionChats`, `getSupergroupFullInfo` + `getChat`, `upgradeBasicGroupChatToSupergroupChat`, `toggleSupergroupIsAllHistoryAvailable`, `setChatDiscussionGroup` |
| Member tag/rank (`peers.setMemberRank`) | `updateChatRank` (and member list replay when opened from member list) | `setChatMemberStatus` custom title / `setChatMemberTag` |
| Channel members (`peers.channelMembers`, `peers.moreChannelMembers`, `peers.setMembersHidden`, `peers.addMembers`) | `PeerChannelMemberCategoriesContextsManager` (`contacts`, `recent`, `loadMore`, `addMembersAllowPartial`), `updateChannelMembersHidden` | `getSupergroupMembers`, `toggleSupergroupHasHiddenMembers`, `addChatMembers` |
| Available reactions & chat reaction settings (`stickers.availableReactions`, `peers.setReactions`) | `engine.stickers.availableReactions()`, `engine.peers.updatePeerReactionSettings` | `getEmojiReaction`, `setChatAvailableReactions` |
| Forum topics (`peers.createForumTopic`, `peers.editForumTopic`, `peers.forum` `canManageTopics`) | `createForumChannelTopic`, `editForumChannelTopic`, `setForumChannelTopicHidden` | `createForumTopic`, `editForumTopic`, `toggleGeneralForumTopicIsHidden` |
| Chat visibility (`peers.visibility`, `peers.setVisibility`, `peers.checkPublicName` peer arg, `peers.revokeInviteLink` empty persistent link) | `peerView`, `adminedPublicChannels`, `LoomAppDataInviteLinkStore`, `validateAddressNameInteractive`, `updateAddressName`, `convertGroupToSupergroup`, `toggleMessageCopyProtection`, `toggleChannelJoinToSend`, `toggleChannelJoinRequest`, `revokePersistentPeerExportedInvitation` | `getChat`, `getSupergroupFullInfo`, `getCreatedPublicChats`, `getChatInviteLinkMembers`, `checkChatUsername`, `setSupergroupUsername`, `upgradeBasicGroupChatToSupergroupChat`, `toggleChatHasProtectedContent`, `toggleSupergroupJoinToSendMessages`, `toggleSupergroupJoinByRequest`, `replacePrimaryChatInviteLink` |
| Avatar constructor defaults (`stickers.avatarDefaults`) | `loadedStickerPack(.animatedEmoji)`, recent/saved/installed stickers, `engine.themes.wallpapers()`, `loadedPeerWithId` | `getChat`, `getAnimatedEmoji`, `getFavoriteStickers`, `getRecentStickers`, `getInstalledStickerSets`, `getInstalledBackgrounds` |
| Group topics (`peers.forum`, `peers.upgradeGroup`, `peers.setForum`) | `Peer.Peer`, `convertGroupToSupergroup`, `setChannelForumMode` | `getChat`, `getSupergroup`, `upgradeBasicGroupChatToSupergroupChat`, `toggleSupergroupIsForum` and client display flags |
| Community administrators (`peers.admins`, `peers.setCommunityAdmin`) | live member categories and `updateMemberAdminRights` | administrator member updates and `setChatMemberStatus` with community permissions |
| Community links (`peers.memberCount`, `peers.createCommunity`, `peers.linkCommunity`) | `ParticipantCount`, `createCommunity`, `toggleCommunityPeerLink` | chat member counts and community creation and linking when supported |
| Community requests (`peers.communityRequests`, `peers.moreCommunityRequests`, `peers.reviewCommunityRequest`, `peers.reviewAllCommunityRequests`) | `CommunityPeerLinkRequestsContext` | a live pending links list with paging and individual or bulk decisions |
| Managed bots (`peers.botUsername`, `peers.createBot`) | `checkBotUsername`, `createBot` | `searchPublicChat` for manager lookup. The pinned TDLib schema lacks managed bot username checks and creation. |
| Username lookup and bot apps (`peers.resolve`, `navigate.botApp`) | `resolvePeerByName`, the in-app browser main app tab | `searchPublicChat` and the bot main Web App |
| Top and recently opened peers (`peers.top`, `peers.opened`) | `recentPeers`, the account's recently opened chats, peer data | `getTopChats` and the client's opened chat history |
| Server clock (`account.timeDifference`) | `AccountContext.timeDifference` | option `unix_time` |
| Removed members (`peers.banned`, `peers.setBanned`, `peers.addMember`) | `PeerChannelMemberCategoriesContextsManager.banned`, `restrictedAndBanned`, `updateMemberBannedRights`, `addMember` | `getSupergroupMembers` (`supergroupMembersFilterBanned`, `supergroupMembersFilterRestricted`), `setChatMemberStatus`, `addChatMember` |
| Joined communities (`peers.communities`) | `updatedCommunitiesState`, `joinedCommunities`, peer and cached data | ordered community ids with live permissions and linked counts |
| Stars rating (`peers.starRating`) | the peer view's `CachedUserData.starRating`, `pendingStarRating` | `userFullInfo.rating`, `pending_rating`, `pending_rating_date` |
| Profile header media and online counts (`peers.expandedPhoto`, `peers.avatarVideo`, `peers.onlineCounts`) | `Peer.Peer` large profile photo, `resources.data`, `resources.fetch`, `chatMessagePhoto`, `peerPhotos`, `recentOnline` / `recentOnlineSmallCounts` | `getUser`/`getChat` (`profile_photo`), `getUserProfilePhotos`, `downloadFile`, `updateFile`, `updateChatOnlineMemberCount` |
| Business hours and location (`business.hours`, `business.location`, `business.timezones`, `business.setHours`, `business.setLocation`) | `Peer.BusinessHours`, `Peer.BusinessLocation`, `cachedTimeZoneList`, `updateAccountBusinessHours`, `updateAccountBusinessLocation` | `userFullInfo.business_info` (`opening_hours`, `location`), `getTimeZones`, `setBusinessOpeningHours`, `setBusinessLocation` |
| Business start page (`business.intro`, `business.setIntro`, `stickers.greeting`) | `Peer.BusinessIntro`, `updateBusinessIntro`, `randomGreetingSticker` | `userFullInfo.business_info.start_page`, `setBusinessStartPage`, `getGreetingStickers` |
| Business quick replies (`business.quickReplies`, `business.renameQuickReply`, `business.deleteQuickReplies`, `business.reorderQuickReplies`) | `shortcutMessageList`, `keepShortcutMessageListUpdated`, `editMessageShortcut`, `deleteMessageShortcuts`, `reorderMessageShortcuts` | `getQuickReplyShortcuts`, `setQuickReplyShortcutName`, `deleteQuickReplyShortcut`, `reorderQuickReplyShortcuts` |
| Business chat links (`business.links`, `business.createLink`, `business.renameLink`, `business.deleteLink`) | `BusinessChatLinks`, `refreshBusinessChatLinks`, `createBusinessChatLink`, `editBusinessChatLink`, `deleteBusinessChatLink` | `getBusinessChatLinks`, `createBusinessChatLink`, `editBusinessChatLink`, `deleteBusinessChatLink` |
| Channel and group boosts (`boosts.channel`, `boosts.loadMore`) | `getChannelBoostStatus`, `ChannelBoostersContext` | `getChatBoostStatus`, `getChatBoosts`, `getChatBoostLink` |
| Translation and AI text editor (`translate.begin`, `translate.remember`, `translate.tone`, `translate.save`, `translate.request`, `translate.copyTranslation`, `translate.translateEntireChat`, `translate.apply`, `translate.openAboutCocoon`, `translate.editStyle`, `translate.deleteStyle`) | `messages.translate`, `translateRichMessage`, `composeMessageWithAI`, `composeRichMessageWithAI`, `composeAIMessageStyles`, `setAiComposeChatStyle`, `deleteAITextStyle`, `unsaveAITextStyle` | `translateText`, `translateMessageText`, `getChat` / `getMessageProperties` for copy protection; AI compose styles need backend equivalents |
| Location picker (`locationPicker.venues`, `locationPicker.storyChoices`, `locationPicker.address`, `locationPicker.focus`, `locationPicker.zoom`, `locationPicker.confirm`, `locationPicker.storyVenue`) | `resolvePeerByName("foursquare")`, `requestChatContextResults`, `CLGeocoder` | `searchPublicChat`, `getInlineQueryResults`, platform geocoding |
| Share and forward picker (`share.folders`, `share.defaults`, `share.items`, `share.copyLink`, `share.premiumRequired`, `share.limitReached`, `share.navigated`, `share.resetPending`, `share.sendToAI`, `share.selectRecipient`, `share.submit`, `share.pickScheduleDate`, `share.showEmoji`, `share.tooltip`, `share.updateMentions`) | `chatListFilterPreferences`, `loomReadTailChatList`, `messageHistoryThreadIndex`, `savedMessagesIndex`, `CachedCommunityData`, `recentPeers`, `recentlySearchedPeers`, `searchLocalPeers`, `searchRemotePeers`, `isPremiumRequiredToContact`, slow-mode and paid-message checks | `getChatFolder`, `getChats`, `getForumTopics`, `getSavedMessagesTopicHistory`, `searchChats`, `searchPublicChats`, `getTopChats`, `canSendMessageToUser` |
| Channel statistics (`stats.channel`, `stats.chartDetail`) | `ChannelStatsContext`, `loadDetailedGraph`, `PeerStoryListContext`, the channel history view | `getChatStatistics` (`chatStatisticsChannel`), `getStatisticalGraph`, `getChatStoryInteractions` |
| Post and story statistics (`stats.post`, `stats.loadMoreForwards`) | `MessageStatsContext`, `StoryStatsContext`, `StoryStatsPublicForwardsContext`, `getStory` | `getMessageStatistics`, `getStoryStatistics`, `getMessagePublicForwards`, `getStoryPublicForwards` |
| Stars subscriptions (`stars.subscription`, `stars.setSubscriptionCancelled`, `stars.fulfilSubscription`) | `StarsSubscriptionsContext`, `fulfillStarsSubscription` | `getStarSubscriptions`, `editStarSubscription`, `reuseStarSubscription` |
| Recommended Mini Apps (`peers.recommendedApps`) | `recommendedAppPeerIds` | `getPopularWebAppBots` |
| Group statistics (`stats.group`) | `GroupStatsContext`, `loadGrowthGraph` and the other on-demand graph loads | `getChatStatistics` (`chatStatisticsSupergroup`), `getStatisticalGraph` |
| Business recipients, chatbot and greeting/away messages (`business.recipients`, `business.chatbot`, `business.setChatbot`, `business.message`, `business.setMessage`, `peers.searchBots`) | `Contacts.List`, `BusinessConnectedBot`, `setAccountConnectedBot`, `BusinessAwayMessage`, `BusinessGreetingMessage`, `shortcutMessageList`, `updateBusinessAwayMessage`, `updateBusinessGreetingMessage`, `searchRemotePeers` | `getContacts`, `getBusinessConnectedBot`, `setBusinessConnectedBot`, `userFullInfo.business_info.away_message` / `greeting_message`, `setBusinessAwayMessageSettings`, `setBusinessGreetingMessageSettings`, `searchPublicChats` |
| Invite recipients (`peers.list`, `peers.cache`, `peers.inviteLink`, `peers.sendInviteLink`) | `EngineDataList` of `Peer.Peer`, local peer cache persistence, `Peer.ExportedInvitation`, `enqueueMessages` | `getUser`/`getChat` per id, local cache, `supergroupFullInfo.invite_link`/`basicGroupFullInfo.invite_link`, `sendMessage` |
| Saved chats (`savedMessages.list`) | Live hidden-chat-filtered saved topic list | `loadSavedMessagesTopics` and `updateSavedMessagesTopic` |
| Downloads (`downloads.items`, `control`, `delete`, `clearRecent`) | Active transfers, recent files and live status by message | `searchFileDownloads`, `toggleDownloadIsPaused`, `removeFileFromDownloads`, `removeAllFilesFromDownloads` |
| Community dialogs (`chats.communityDialogs`, `searchCommunity`, `collapseCommunity`, `changeCommunityLink`, `rememberCommunityPeer`) | Linked chat previews, paged search and membership actions | `searchMessages`, `searchChatMessages`, `searchPublicPosts`, `addRecentlyFoundChat` and backend-specific community links |
| Stars checkout (`payments.starsInvoice`, `payments.payStars`) | Bound invoice, peer, balance and payment submission | `getPaymentForm`, `getStarTransactions` and `sendPaymentForm` |
| Premium gifts (`gifts.premiumOptions`, `gifts.buyPremium`) | Bound recipients, store products and checkout | `getPremiumGiftPaymentOptions`, `getPaymentForm`, `sendPaymentForm` and platform billing |
| Paid reactions (`messages.paidReactions`, `messages.sendPaidReaction`, `messages.setPaidReactionPrivacy`) | Message reaction leaders or live stream snapshot, message and stream send callbacks, `updateStarsReactionPrivacy` | `getMessage`, `updateMessageInteractionInfo`, `addPendingPaidMessageReaction`, `commitPendingPaidMessageReactions`, `setPaidMessageReactionType` for messages. The bundled TDLib has no stream equivalent. |
| Reaction identities (`peers.reactionSenders`) | `channelsForPublicReaction` filtered by chat visibility | `getChatAvailablePaidMessageReactionSenders` for the target chat |
| Gift listings (`gifts.resaleFloor`, `gifts.listForSale`) | `cachedStarGifts`, `ProfileGiftsContext.updateStarGiftResellPrice`, `updateStarGiftResalePrice` | `getAvailableGifts`, `setGiftResalePrice` |
| Gift bids (`gifts.bidding`, `gifts.submitBid`) | Bound live auction and a single payment session for both bid forms | `getGiftAuctionState`, `getPaymentForm` and `sendPaymentForm` |
| Application passcode lock (`app.passlocked`) | Live application passlock signal | Local application state, no TDLib method |
| Collectible deposit (`gifts.depositFee`, `gifts.prepareDeposit`) | Bound fee estimate, `depositStarGift` and local transfer preparation | Client wallet and deposit payload service, no direct TDLib method |
| Wallet replacement (`payments.createWallet`, `payments.resetWalletTooltip`) | Bound native key authorization and wallet creation, account notice reset | Client keychain and local notice, no direct TDLib method |
| Public wallet card (`payments.walletCard`) | Bound peer cached card, live account wallet address and card media | `getUserFullInfo` and `updateUserFullInfo` plus client wallet, no direct TDLib card method |
| Invoice checkout (`payments.checkout`, `payments.selectShipping`, `payments.savePaymentMethod`, `payments.preparePayment`, `payments.submitPayment`) | Bound form, validated order, temporary password, provider liability and payment | `getPaymentForm`, `validateOrderInfo`, `getTemporaryPasswordState`, `createTemporaryPassword`, `sendPaymentForm` plus client selections and liability notice |
| Hosted playback (`app.playbackState`, `app.replayMedia`) | Observe and replay a named media slot on the calling screen | Local playback, no TDLib method |
| QR matrix and wallet onramp (`app.qrMatrix`, `payments.prepareOnramp`, `app.openOnramp`) | Local QR modules, `getOnrampProviders` and `createOnrampSession` with one-use navigation | Local QR generator and wallet provider, no direct TDLib method |
| Gift orders (`gifts.order`, `send`, `buyPremiumWithStars`, `buyPremium`, `previewUpgrade`, `navigate.giftAuthor`, `giftAuctionBid`) | Recipient-bound gift or Premium option, auction updates, author, preview and payment forms with entities | `getAvailableGifts`, `getGiftAuctionState`, `getGiftUpgradePreview`, `getUserFullInfo`, `sendGift`, `getPaymentForm`, `sendPaymentForm` and platform billing |
| Gift resale (`gifts.resale`, `resaleNext`, `resaleQuery`, `resaleSort`, `resaleCollections`, `resaleCurrencies`, `resaleAttributes`, `reloadCraftInventory`) | Recipient-bound listings, owned crafting inventory and filters. Selection, menus and purchase confirmation use `app` and `navigate` | `getGiftsForResale`, `getAvailableGifts`, `getReceivedGifts`, `getChatRevenueStatistics` and `sendResoldGift` |
| Wallet recipients (`payments.walletRecipients`, `searchRecipients`, `transferLink`, `transferAddress`, `navigate.walletPeer`, `walletRecipient`, `walletReceive`, `moveToGifts`) | Visible direct contacts and verified addresses. Public keys stay with the bound wallet | `getChats`, `searchContacts`, `searchPublicChats`, `getUser` plus wallet address and TON domain resolution |
| Stars and TON receipts (`payments.receipt`, `gifts.convert`, `toggleSaved`, `deleteReceived`, `previewUpgrade`, `navigate.transferGift`) | Bound transaction and updates, associated users, media and gift reference | `getStarTransactions`, `getReceivedGift`, `getUser`, `sellGift`, `toggleGiftIsSaved`, `getGiftUpgradePreview` and `transferGift`. Deletion needs a backend-specific equivalent |
| Gift albums (`gifts.inventory(peerId)`, `selectCollection`, `createCollection`, `renameCollection`, `deleteCollection`, `toggleMembership`, `reorderCollections`, `togglePin`, `toggleWear`, `setNotifications`) | Live collections when the requested peer matches the bound profile, with shared inventory paging and filters | `getReceivedGifts`, `getGiftCollections`, `createGiftCollection`, `setGiftCollectionName`, `deleteGiftCollection`, `reorderGiftCollections`, `setPinnedGifts`, `setEmojiStatus` and profile notification settings |
| Collectible inventory (`payments.collectible`, `selectCollectible`, `collectiblesNext`, `cardCollections`, `gifts.displayOnProfile`) | Paged wallet items, cached then refreshed gift traits, eligible card backgrounds and profile display | Wallet inventory plus `getUpgradedGift`, `getAvailableGifts` and an on-chain profile display adapter |
| Wallet key access (`payments.walletKeys`, `enableBackup`, `disableBackup`, `navigate.showPhrase`, `enterPhrase`, `openPrevious`, `deleteWallet`, `app.walletAnswer`) | Capabilities, previous accounts and pending authorization. Passwords, phrases and prepared key changes stay native | No TDLib key management equivalent. Requires the wallet keychain and signing provider |
| Protected word input (`app.secretWords`, `wordCount`, `editWord`, `wordSuggestions`, `applySuggestion`, `pasteWords`, `pasteIntoWord`, `wordClipboard`, `clipboardIsPhrase`, `clearWords`, `submitWords`, `cancelWords`) | Native secret fields and suggestions. Only validation classes, positions, counts and status cross into Loom | No TDLib equivalent. Local secure input and a wallet key provider |
| Wallet history and balances (`payments.walletDashboard`, `walletNext`, `setFiatCurrency`) | Live transactions, collectibles, wallet balances, two-step status, TON revenue and on-ramp | Wallet adapter plus `getPasswordState`, `getMe` and `getChatRevenueStatistics` |
| Stars and TON ledger (`payments.ledger`, `ledgerNext`, `subscriptionsNext`, `purchaseStars`, `withdrawRevenue`) | Paged history, subscriptions, top-ups, gift options, revenue, invoice and protected withdrawal | `getStarTransactions`, `getStarSubscriptions`, `getStarPaymentOptions`, `getStarGiftPaymentOptions`, `getStarRevenueStatistics`, `getPaymentForm`, `getStarWithdrawalUrl` and wallet adapter |
| Transfer drafts (`payments.transferDraft`, `setTransferAmount`, `submitTransfer`, `cancelTransfer`) | Recipient, live gasless quota, fee estimate and authorized peer transfer. The signing session retains the destination and public key | Wallet adapter and `getUser`. No TDLib signing equivalent |
| Transfer review (`payments.transferReview`, `setTransferComment`, `toggleEncryption`, `decryptComment`, `confirmTransfer`, `checkFirstTransfer`) | Bound transfer or transaction updates, protected comment session, confirmation and first receipt notice | Wallet adapter, `getUser` and `hideSuggestedAction`. No TDLib signing equivalent |
| Collectible gifts (`gifts.detail`, `nextUpgrade`, `upgrade`, `unlist`, `wear`, `dropOriginal`) | Live ownership, original parties, upgrade pricing, resale, gift status and theme | `getUpgradedGift`, `getReceivedGifts`, `getGiftUpgradePreview`, `upgradeGift`, `setGiftResalePrice`, `setEmojiStatus`, `setChatTheme` plus wallet adapter for on-chain ownership |
| Bound TON Connect approvals (`payments.walletRequest`, `payments.approveWalletRequest`, `payments.rejectWalletRequest`) | WalletContext request, permissions, operation messages, fees and native authorization | No TDLib equivalent. Keep TON Connect, wallet state and signing in the wallet engine. |
| Wallet connections (`payments.walletApps`, `payments.disconnectWallet`) | Live TON Connect manifests and confirmed session removal by signed decimal ID or all | Client TON Connect sessions, no direct TDLib method |
| Staking (`payments.staking`, `payments.refreshStaking`, `payments.submitStake`) | Live pool, balance and withdrawal records, visible demand and signing limited to the bound amount form | Wallet engine and local signing, no TDLib method |
| Selected fiat quote (`payments.walletRate`) | Live wallet exchange rate and currency symbol | Client wallet, no TDLib method |
| On-chain funds (`payments.walletBalance`) | Live wallet balance in nanograms | Client wallet, no TDLib call |
| Checkout (`payments.billing`, `countries`, `requestedInfo`, `validate`, `tokenize`) | Local billing calendar, invoice-scoped info validation and provider tokenization | `validateOrderInfo` and client-side provider SDK |
| Peer discovery and threads (`peers.discovery`, `chats.topics`) | Frequent, recent, local and public peer search, signed-in accounts and forum lists. Bound chat tabs and columns reuse each live topic snapshot with unread counts, mute, pin and closed state. | `getTopChats`, `searchChats`, `searchPublicChats`, `getForumTopics` and local accounts |
| Folder membership and sharing (`folders.joinInvite`, `memberCounts`, `leave`, `dismissUpdates`, `invitations`, `exportLink`, `removeLink`) | Engine folder joins, membership counts, leave, updates by bound or displayed folder ID and invite export or removal | `addChatFolderByInviteLink`, `processChatFolderNewChats`, `deleteChatFolder`, `getChatFolderInviteLinks` and `createChatFolderInviteLink` |
| Folder invitations (`folders.linkPeers`, `editLink`, `deleteLink`) | Bound filter and invite, peer subscription, edit or delete with hidden peers preserved | `editChatFolderInviteLink` and `deleteChatFolderInviteLink` |
| Public chats (`peers.publicChannels`, `checkPublicName`, `revokePublicName`, `createChannel`) | Address availability, visible admined channels, username updates and channel creation | `getCreatedPublicChats`, `checkChatUsername`, `setSupergroupUsername` and `createNewSupergroupChat` |
| Group creation (`peers.names`, `account.privacyTimer`, `peers.createGroup`) | Peer snapshots, account privacy settings, group or supergroup creation and initial membership | `getUser`, `getDefaultMessageAutoDeleteTime`, `createNewBasicGroupChat`, `createNewSupergroupChat` and `addChatMembers` |
| Frequent contacts, birthdays and peer search (`contacts.frequent`, `contacts.birthdays`, `peers.searchPublic`) | Recent users with presence, visible birthdays, local and delayed remote matches | `getTopChats`, `getUserFullInfo`, `searchChats` and `searchPublicChats` |
| Profile gifts (`gifts.inventory`, `loadInventory`, `sortInventory`, `filterInventory`) | `ProfileGiftsContext` scoped to the requesting document | `getReceivedGifts` with offset, sort and filter options |
| Saved chats (`savedMessages.search`, `togglePin`, `reorder`, `delete`, `unhide`) | `searchLocalSavedMessagesPeers` and forum thread pin/order/removal, private chat visibility | locally filter `loadSavedMessagesTopics` updates, `toggleSavedMessagesTopicIsPinned`, `setPinnedSavedMessagesTopics`, `deleteSavedMessagesTopicHistory`, local visibility |
| Gift model, symbol and backdrop traits (`gifts.variants`) | `getStarGiftUpgradeAttributes` with preview media bound to the requested gift | `getGiftUpgradePreview` |
| Crafting (`gifts.crafting`, `gifts.craft`) | `CraftGiftsContext`, upgrade attributes, cached gifts and profile updates | `getGiftUpgradePreview` plus the backend’s crafting operation and refreshed `getReceivedGifts` |
| Recipient catalog (`gifts.catalog`, `gifts.checkLock`, `gifts.transfer`) | Peer data, cached Stars gifts, profile gifts, `checkCanSendStarGift` and `transferStarGift` | `getAvailableGifts`, `getReceivedGifts` and `transferGift` with recipient restrictions and availability checked before sending |
| Gift auctions (`gifts.activeBids`, `gifts.bidStatus`, `gifts.auction`, `gifts.acquired`, `gifts.prepareUpgrade`) | `GiftAuctionContext.state`, `getGiftAuctionAcquiredGifts`, `getStarGiftUpgradeAttributes` | `getGiftAuctionState`, `getGiftAuctionAcquiredGifts`, `getGiftUpgradePreview` |
| Gift offers (`peers.messageFee`, `gifts.sendOffer`) | `Peer.SendPaidMessageStars`, `sendStarGiftOffer` | `userFullInfo.outgoing_paid_message_star_count`/`supergroup.paid_message_star_count`, `sendGiftPurchaseOffer` |
| Audio playlist (`audioPlaylist.tracks`, `savedIds`, `scrollToTrack`, `play`, `searchArtist`, `page`, `setSaved`, `sendToSelf`, `move`) | `savedMusicIds`, `addSavedMusic`, `removeSavedMusic`, `ProfileSavedMusicContext`, chat music history and active native audio player | `getUserProfileAudios`, `addProfileAudio`, `removeProfileAudio`, `setProfileAudioPosition`, `searchChatMessages` with `searchMessagesFilterAudio` and local player |
| Folders sidebar (`foldersSidebar.select`, `allMuted`, `perform`, `move`, `edit`) | `currentChatListFilters`, `NotificationSettings`, `updateMultiplePeerMuteSettings`, `markAllChatsAsReadInteractively`, `updateChatListFiltersInteractively` and sidebar navigation | `getChatFolder`, `getChatNotificationSettings`, `setChatNotificationSettings`, `viewMessages`, `reorderChatFolders` and local sidebar navigation |
| Invite joins (`peers.joinInvite`) | `joinChatInteractively(with:)`, run in the screen's analytics presentation through the `analytics` hook | `joinChatByInviteLink` (a pending request when the link needs approval) |
| Join requests (`peers.joinRequests`, `peers.moreJoinRequests`, `peers.reviewJoinRequest`, `peers.reviewAllJoinRequests`) | `PeerInvitationImportersContext` with `.requests(query:)`; the full list comes from the `joinRequests` hook, which hands over the context the opener shares | `getChatJoinRequests`, `processChatJoinRequest`, `processChatJoinRequests` |
| Invite links (`peers.inviteLinks`, `peers.moreInviteLinks`, `peers.inviteLinkDetails`, `peers.moreInviteImporters`, `peers.createInviteLink`, `peers.editInviteLink`, `peers.revokeInviteLink`, `peers.deleteInviteLink`, `peers.deleteRevokedInviteLinks`) | `LoomAppDataInviteLinkStore`, one per chat and admin, shared with the profile and the chat settings through `inviteLinkStore(_:adminId:)`: `direct_peerExportedInvitations` pages, `peerExportedInvitationsCreators` (reloaded when the admins change), `peerInvitationImporters(.invite(invite:requested:))`, and `create`/`edit`/`revoke`/`delete`/`deleteAllRevokedPeerExportedInvitations` | `getChatInviteLinks`, `getChatInviteLinkCounts`, `getChatInviteLinkMembers`, `getChatJoinRequests` with `invite_link`, `createChatInviteLink`/`createChatSubscriptionInviteLink`, `editChatInviteLink`, `revokeChatInviteLink`, `deleteRevokedChatInviteLink`, `deleteAllRevokedChatInviteLinks` |
| Affiliate programs (`peers.affiliatePrograms`, `peers.moreAffiliatePrograms`, `peers.affiliateProgram`, `peers.affiliateTargets`, `peers.connectAffiliate`, `peers.leaveAffiliateProgram`, `peers.starRefProgram`, `peers.setStarRefProgram`) | `suggestedStarRefBots` (date, profitability, revenue) and `connectedStarRefBots` contexts, one store per peer that `peers.affiliateProgram` also looks into; `getPossibleStarRefBotTargets`, `connectStarRefBot`, `EngineConnectedStarRefBotsContext.remove(url:)`, `Peer.StarRefProgram`, `updateStarRefProgram` | `searchAffiliatePrograms` (`affiliateProgramSortOrder*`), `getConnectedAffiliatePrograms`, `connectAffiliateProgram`, `disconnectAffiliateProgram`, `getOwnedBots` and the administered channels for targets, `userFullInfo.bot_info.affiliate_program`, `setChatAffiliateProgram` |
| Stars revenue (`peers.starsRevenue`) | `StarsRevenueStatsContext` (`peerStarsRevenueContext(ton: false)`) balances | `getStarRevenueStatistics` (`status`: `current_amount`, `available_amount`, `total_amount`, `withdrawal_enabled`, `next_withdrawal_in`) |
| Limit usage (`account.limitUsage`) | pinned item ids of a chat list group, `updatedChatListFilters`, the recent GIF and faved sticker lists, `channelAddressNameAssignmentAvailability` and `adminedPublicChannels` | `getChats` pinned counts, `getChatFolders`, `getSavedAnimations`, `getFavoriteStickers`, `checkCreatedPublicChatsLimit` and `getCreatedPublicChats` |
| Peer facts (`peers.chat`) | `NotificationSettings`, `PeerReadCounters`, `IsBlocked`, `PeerSettings`, `AboutText` | `getChat` (`notification_settings`, `unread_count`, `block_list`, `action_bar`), `getUserFullInfo` (`bio`, `need_phone_number_privacy_exception`) |
| Payment receipt (`messages.receipt`) | `payments.requestBotPaymentReceipt` | `getPaymentReceipt` |
| Unread (`chats.unread`) | `PeerReadCounters` and `MessageCounterStatsView` | `updateChatReadInbox`, `updateChatIsMarkedAsUnread`, `updateChatUnreadMentionCount`, `updateChatUnreadReactionCount` and backend poll counters |
| Message (`messages.get`) | `EngineData.Item.Messages.Message` | `getMessage` |
| Chat themes (`themes.chat`, `themes.chatCatalog`, `themes.applyChat`, `themes.moreChatThemes`, `themes.removeChatWallpaper`, `app.previewChatTheme`, `navigate.chatWallpaper`) | Standard themes, paged collectible themes, owner lookup and chat wallpaper settings | getChat, updateChatThemes, setChatTheme and deleteChatBackground. Collectible themes require a backend extension and previews use client artwork. |
| Wallpaper gallery (`themes.wallpaperGallery`, `themes.previewWallpaper`, `themes.applyWallpaper`, `themes.deleteWallpaper`, `themes.importWallpaper`, `themes.cancelWallpaperImport`) | `themes.wallpapers`, `themes.setChatWallpaper`, `deleteWallpaper`, `updateThemeInteractivetly`, thumbnail pipeline and file import | `getInstalledBackgrounds`, `setChatBackground`, `removeInstalledBackground`, `setDefaultBackground` |
| Message moderation (`messages.moderation`, `messages.moderationChats`, `messages.moderate`) | Selected messages, community participant chats, participant counts and scoped rights updates | getChatMember, getSupergroupFullInfo, setChatMemberStatus, deleteMessages, deleteChatMessagesBySender and reportChat. Linked community and author reaction removal require backend support. |
| Rich message generation (`messages.composeRich`) | `composeRichMessageWithAI` with a custom prompt and a screen-local preview | The pinned TDLib schema lacks custom-prompt rich message generation. |
| Business bot in a chat (`chats.toggleManagingBot`, `chats.removeManagingBot`) | `toggleChatManagingBotIsPaused`, `removeChatManagingBot` | `toggleBusinessConnectedBotChatIsPaused`, `removeBusinessConnectedBotFromChat` |
| Paid message exception (`peers.prepareFeeException`, `peers.finishFeeException`) | `getPaidMessagesRevenue`, `addNoPaidMessagesException` | `getPaidMessageRevenue`, `allowUnpaidMessagesFromUser` where supported |
| Dice game (`account.emojiGame`) | `EngineData.Item.Configuration.EmojiGame` | No equivalent in the pinned TDLib schema. Return empty parameters and a null stake until supported. |
| Users and contacts (`contacts.list`, `contacts.directory`, `contacts.firstVisible`) | `EngineData.Item.Contacts.List` with the account visibility filter | `getContacts` + `updateUserStatus` |
| Chat selection (`chats.location`, `chats.refreshSelection`) | Active account chat location | Client-side navigation state |
| Files and media (`telegram.messages.media`, `mediaCounts`) | `messageView` with tags | `searchChatMessages` with a filter, `getChatMessageCount` |
| Folders (`chats.folders`, `folders.reorder`) | `updatedChatListFilters`, `updateChatListFiltersInteractively` with absolute tab indexes | `updateChatFolders`, `getChatFolder`, `reorderChatFolders` |
| Settings and app facts (`settings.get`, `settings.set`, `app.*`, `app.features`) | app preferences and build facts | Local preferences for `input.channel_hashtag_used` and `emoji.suggest`, `getOption` for server options |
| Network usage (`network.usage`, `network.resetUsage`) | `accountNetworkUsageStats` (re-read every 5 s, `reset: [.wifi, .cellular]`) | `getNetworkStatistics`, `resetNetworkStatistics` |
| Keyboard shortcuts (`app.shortcuts`, `app.setShortcuts`) | the app's `Shortcuts` store (LoomAppKit), not the engine | the same app store; TDLib has no shortcuts |
| On-device speech (`transcription.*`) | the app's `SpeechModels` (OnDeviceSpeech), not the engine | the same app models; TDLib has no on-device speech |
| Passcode settings (`passcodeSettings.state`, `setTimeout`, `setTouchId`) | the account manager's access challenge, `PasscodeSettings` and `AdditionalSettings` (InAppSettings), the app configuration's `wallet_available`, the wallet protection hook | the same local app settings; TDLib has no local passcode |
| Notification tones (`notifications.sounds`, `setTone`, `playTone`, `uploadTone`, `removeTone`) | `notificationSoundList`, `uploadNotificationSound`, `removeNotificationSound`, the in-app, global, reaction and peer tone settings | `getSavedNotificationSounds`, `addSavedNotificationSound`, `removeSavedNotificationSound`, `setScopeNotificationSettings`, `setChatNotificationSettings` |
| Notification settings (`notifications.preferences`, `reactions`, `category`, `exception`, `toggle`, `setReactions`, `toggleReactionSender`, `resetAll`, the category toggles and the exception edits) | in-app and global notification settings, `notificationExceptionsList`, peer notification settings, `updatePeerMuteSetting`, `updatePeerDisplayPreviewsSetting`, the story mute, sender and sound settings, `removeCustomNotificationSettings`, `resetPeerNotificationSettings`, the current session's call and secret chat flags | `getScopeNotificationSettings`, `setScopeNotificationSettings`, `getChatNotificationSettingsExceptions`, `setChatNotificationSettings`, `resetAllNotificationSettings`, `getReactionNotificationSettings`, `setReactionNotificationSettings`, `toggleSessionCanAcceptCalls`, `toggleSessionCanAcceptSecretChats` |
| Boost slots (`boosts.mine`, `boosts.apply`) | `getMyBoostStatus`, `applyChannelBoost` | `getAvailableChatBoostSlots`, `boostChat` |
| `selectColor.state/select/selectCollection/loadMore/apply`, emoji, wallpaper, boost and purchase commands | Screen-scoped profile draft, gifts and resale pages, boost status, payment forms, account and channel appearance | `getUserFullInfo`, `getReceivedGifts`, `getChatBoostStatus`, `getPaymentForm`, `sendPaymentForm`, `setAccentColor`, `setProfileAccentColor` |
| `loomdev.state` and typed workspace commands | The active developer window supplies project files, history, preview controls, local tools and documentation. Other screens get no workspace. | Local services, no TDLib equivalent |
| `developer.settings`, diagnostics, preferences, reset and launch commands | Scoped to the app developer screen, local diagnostics, network engine and settings | Local services, no TDLib equivalent |
| Settings sidebar (`settingsRoot.state/destination/statusEffect`, status flight, section navigation, search, help and wallet) | Account-scoped sidebar snapshot, active destination, status media, navigation and keyboard focus | Local account manager and UI, `getMe` and `getSupportUser` |
| `passkeys.initial`, `passkeys.create`, `passkeys.delete` | Account list at opening, cancellable platform authorization and registration, deletion | `getPasskeys`, `getPasskeyRegistrationOptions`, `registerPasskey`, `removePasskey` |
| Proxy preferences and secure editor (`proxy.settings`, `proxy.servers`, `proxy.preview`, `proxy.enable/disable/connect/remove/useForCalls/edit/check/clearSecrets/copyLink/save`) | Shared proxy settings and connection status, screen-local IDs, secure fields and QR handles | `getProxies`, `pingProxy`, `enableProxy`, `disableProxy`, `addProxy`, `editProxy`, `removeProxy` and local editor |
| Proxy link offer (`proxy.ping`, `proxy.add`) | `MTProxyConnectivity.pingProxy`, `updateProxySettingsInteractively` | `pingProxy`, `addProxy` |
| Premium gift codes (`boosts.applyGiftCode`) | `applyPremiumGiftCode` | `applyPremiumGiftCode` |
| Premium onboarding (`premium.boarding`, `premium.dismissPerk`, `premium.logAccept`) | `Configuration.PremiumPromo`, `Peer.AdsEnabled`, `Peer.Peer`, `CloudPremiumStickers`, `resolveInlineStickers`, `loadedStickerPack`, `addAppLogEvent`, `FastSettings.dismissPremiumPerk` | `getPremiumState`, `getPremiumStickers`, `getUser`, `getStickerSet`, `canPurchaseFromStore` and local preferences |
| Account username (`account.checkUsername`, `account.setUsername`) | `validateAddressNameInteractive`, `updateAddressName` | `checkChatUsername`, `setUsername` |
| Terms of Service (`terms.state`, `terms.accept`, `terms.deleteAccount`) | `termsOfServiceUpdate`, `acceptTermsOfService`, `deleteAccount` | `updateTermsOfService`, `acceptTermsOfService`, `deleteAccount` |
| Cloud theme creation (`themes.create`) | `createTheme` with the app palette file and preview, then the app's cloud theme setting | no TDLib equivalent: TDLib has no cloud theme upload (`getChatThemes` lists the server's themes only) |
| Inactive chats (`peers.inactiveChannels`, `peers.leaveChannels`) | `inactiveChannelList`, `ensurePeersAreLocallyAvailable`, `removePeerChat` | `getInactiveSupergroupChats`, `leaveChat` |
| Login email (`account.sendLoginEmailCode`, `account.verifyLoginEmail`) | `sendLoginEmailChangeCode`, `verifyLoginEmailChange` with the code from the calling screen's secret field | `setLoginEmailAddress`, `checkLoginEmailAddressCode` |
| Account reset cancel (`account.nextResetCode`, `account.cancelReset`) | `requestNextCancelAccountResetOption`, `requestCancelAccountReset` | no TDLib equivalent (the reset cancel link is handled by the server's web flow); `resendAuthenticationCode` is the closest |
| Keep Media exceptions (`storage.exceptions` and its actions) | `AccountSpecificCacheStorageSettings` preferences, `updateAccountSpecificCacheStorageSettingsInteractively` | no TDLib equivalent: TDLib's storage optimizer (`optimizeStorage`) takes chat ids per call and keeps no per-chat setting |
| AI Editor styles (`aiStyles.customSlugs`, `aiStyles.example`, `aiStyles.create`, `aiStyles.edit`, `aiStyles.delete`) | `composeAIMessageStyles`, `getAIComposeToneExample`, `createAITextStyle`, `editAITextStyle`, `deleteAITextStyle`, `unsaveAITextStyle` | no TDLib equivalent yet (AI compose styles are not in TDLib's API) |
| Message privacy and fee exceptions (`account.setMessagePrivacy`) | `updateNonContactChatsPrivacy`, `updateSelectiveAccountPrivacySettings(.noPaidMessages)` | `setNewChatPrivacySettings`, `setUserPrivacySettingRules` |
| Lockdown contacts only (`lockdown.privacy`, `lockdown.setContactsOnly`) | `requestAccountPrivacySettings`, `updateSelectiveAccountPrivacySettings`, `updateNonContactChatsPrivacy` | `getUserPrivacySettingRules`, `setUserPrivacySettingRules`, `setNewChatPrivacySettings`; Lockdown Mode itself (`lockdown.state` and its actions) is app storage, not account data |
| Cloud password (`account.twoStep*`) | TelegramEngine.Auth verification, email and recovery requests with credentials retained only by the native flow | `getPasswordState`, `setPassword`, `setRecoveryEmailAddress`, `checkRecoveryEmailAddressCode`, `requestPasswordRecovery`, `recoverPassword`, `resetPassword`, `cancelPasswordReset` |
| `account.checkThemeSlug`, `account.updateTheme`, `account.chooseThemePalette` | Theme availability, palette picker and theme changes | Local selection and account cloud theme service |
| `account.privacyRule`, `account.selectPrivacyMode`, `account.privacyExceptions`, `account.savePrivacyRule`, `account.removeFallbackPhoto` | Observe and save a rule, edit its exceptions and manage the public profile photo. | `getUserPrivacySettingRules`, `setUserPrivacySettingRules`, `deleteProfilePhoto` and local pickers. |
| `account.privacyState`, `account.openPrivacy`, `account.refreshTwoStep` | Observe privacy settings and open a rule with its exceptions. | `getUserPrivacySettingRules`, `getPasswordState`, active sessions and device settings. |
| `account.setAccountTimeout`, `account.setSuggestions`, `account.clearDrafts`, `account.setSensitiveContent`, `account.setSecretPreview` | Update privacy preferences or clear cloud drafts. | `setAccountTtl`, `setOption`, `clearAllDraftMessages` and local secret chat preferences. |
| `account.profile`, `account.updateProfile`, `account.setBirthday` | Observe saved names, bio, business fields, birthday, avatar and personal channel. Save changed fields and remove or set a birthday. | `getMe`, `getUserFullInfo`, `setName`, `setBio`, `setBirthdate`. |
| `account.pickAvatar`, `account.cancelAvatar`, `account.setAvatarActive`, `account.disposeAvatar`, `account.profileLimit`, `account.openProfileColors`, `account.openBirthdayPrivacy`, `account.pickBirthday` | Native avatar acquisition, upload lifecycle, birthday and privacy pickers. | Platform services and `setProfilePhoto`. |
| `themes.catalog`, `themes.pickTheme`, `themes.accent`, `themes.editTheme`, `themes.removeTheme`, `themes.reset` | Subscribe to available themes and their previews. Select a theme or accent, edit, remove or reset. | Local appearance plus cloud theme storage. TDLib has no desktop palette equivalent. |
| `themes.bubbles`, `themes.fontSize`, `themes.fontFamily`, `themes.monochrome`, `themes.toggleDark`, `themes.dockIcon` | Update display preferences. | Local preferences, no TDLib call. |
| `app.skinCatalog`, `app.chooseSkin`, `app.importSkin` | Observe available skins, choose an installed skin or open the platform file picker. | Local skin service, no TDLib call. |
| 3D model viewer (`modelViewer.open`, `showInFinder`, `saveAs`) | Local prepared model copy and file-panel actions on the calling screen | Local file services, no TDLib call |
| News feed, reader, search and settings (`newsSettings.*`, `newsHome.*`, `newsList.*`, `newsSearch.*`) | `engine.feed.*`, `engine.peers.joinChannel`, `updatePeerMuteSetting`, plus live feed/reader/search host | `joinChat`, `setChatNotificationSettings`; feed settings/ranking have no TDLib equivalent yet |
| Local AI assistant screens (`aiAccess.*`, `aiAgentEditor.save`, `ai.*`, `aiProfile.*`, `aiAgentProfile.*`, `assistantSidebar.*`, `assistantTab.*`, `shortcutLibrary.*`, `dictator.*`) | LocalAgent daemon, device-local access/shortcut/conversation stores and Dictator installer | Local agent service, no TDLib call |
| `account.themePreview`, `account.applyThemePreview` | Watch the current cloud theme draft and install it with the selected chat mode | Local preview and theme preferences, with files from `downloadFile` |
| Automatic night mode (`account.nightSchedule`, `nightThemes`, `setNightMode`, `setNightHours`, `setNightTheme`, `locateNight`) | Local preferences, system location, thumbnail cache and cloud themes | Local preferences and platform services with cloud theme data from the active account |
| Settings search (`account.settingsCatalog`, `openSetting`, `clearRecentSettings`) | Settings and FAQ entries, device-local recent items and navigation | Local search catalog, independent of TDLib |
| Hidden space (`account.hiddenSpaceOpen`, `checkHiddenPhrase`, `saveHiddenPhrase`, `deleteHiddenSpace`) | Device-local store and native secret fields | Same local bindings, independent of TDLib |
| Countries (`app.countries`) | `localization.getCountriesList` | `getCountries` |
| Limits and config (`account.limits`, `account.config`) | `Configuration.UserLimits`, `Configuration.App` | `getOption` (`*_limit`), `getApplicationConfig` |
| Sticker packs (`stickers.packs`, `featured`, `archived`) | `ItemCollections.InstalledPackInfos`, `viewTracker.featuredStickerPacks`, `stickers.archivedStickerPacks` | `getInstalledStickerSets` + `updateInstalledStickerSets`, `getTrendingStickerSets`, `getArchivedStickerSets` |
| Sticker writes (`stickers.remove`, `reorder`, `removeArchived`) | `removeStickerPackInteractively`, a postbox reorder (`loomReorderStickerPacks`), `removeArchivedStickerPack` | `changeStickerSet`, `reorderInstalledStickerSets` |
| Blocked peers and websites | `BlockedPeersContext`, `WebSessionsContext` | `getBlockedMessageSenders`, `setMessageSenderBlockList`, `getConnectedWebsites`, `disconnectWebsite`, `disconnectAllWebsites` |
| Age verification | Account configuration and `resolvePeerByName` | `getApplicationConfig`, `searchPublicChat` and the app's Mini App policy |
| Language packs and translation preferences | `Configuration.LocalizationList`, base app settings and the local translation catalog | `getLocalizationTargetInfo` and local preferences |
| Download categories | Automatic download and autoplay preferences | Local preferences for media types and chat categories |
| Account notices (`account.dismissNotice`) | `dismissServerProvidedSuggestion` for Premium grace and birthday suggestions, local notification settings for macOS support | `hideSuggestedAction`, local macOS preference |
| Pending login (`session.review`) | Check the first pending review id, then `confirmNewSessionReview` or `terminateAnotherSession` | `updateUnconfirmedSession`, `confirmSession`, `terminateSession` |
| Sessions and device | `ActiveSessionsContext`, local device model | `getActiveSessions`, `setInactiveSessionTtl`, `toggleSessionCanAcceptCalls`, `toggleSessionCanAcceptSecretChats`, `terminateSession`, `terminateAllOtherSessions` |
| Archive preferences and the default message timer | `archive.settings()`, `globalAutoremove.current()` | `archive.set(key, on)`, `globalAutoremove.commit(seconds)`, `await globalAutoremove.applyToExisting(seconds)` |
| Sticker preferences and quick reactions | `stickers.preferences()`, `stickers.quickReaction()` | `stickers.setSuggest(mode)`, `stickers.setLoop(on)`, `stickers.toggleDynamicOrder()`, `stickers.setQuickReaction(reaction)` |
| Interface language (`language.apply`, `dismissSuggestion`) | `localization.downloadAndApplyLocalization`, `markSuggestedLocalizationAsSeenInteractively` | `setOption("language_pack_id")` after `synchronizeLanguagePack`; no TDLib suggestion state, the app keeps it |
| Writes (`contacts.add`, `contacts.import`, `chats.convertToBroadcastGroup`, `savedMessages.setTagTitle`) | `addContactInteractively`, `importContact`, `convertGroupToGigagroup`, `setSavedMessageTagTitle` | `addContact`, `importContacts`, `toggleSupergroupIsBroadcastGroup`, `setSavedMessagesTagLabel` |
| Chat rules (`peers.chat` `autoremoveTimeout`, `canSetAutoremove`, `canClearHistory`, `canClearForEveryone`) | `CachedData` `autoremoveTimeout`, the peer's admin rights, `Configuration.Limits` | `chat.message_auto_delete_time`, `can_be_deleted_only_for_self`, `can_be_deleted_for_all_users`, the member's rights |
| Forum topic order (`chats.setPinnedTopics`) | `setForumChannelPinnedTopics` | `setPinnedForumTopics` |
| Channel direct messages (`chats.mainPeer`, `chats.setDirectMessages`) | `RenderedPeer.chatOrMonoforumMainPeer`, `updateChannelPaidMessagesStars` | Resolve the linked channel from supergroup updates and set its direct message settings |
| Account balances (`account.stars`, `account.ton`) | The account's Stars and TON contexts | Subscribe to balance updates for the signed-in account |
| Message writes (`messages.setFactCheck`, `removeFactCheck`, `chats.setAutoremove`, `chats.clearHistory`) | `editMessageFactCheck`, `deleteMessageFactCheck`, `setChatMessageAutoremoveTimeoutInteractively`, `clearHistoryInteractively` | `setMessageFactCheck`, `setChatMessageAutoDeleteTime`, `deleteChatHistory` |
| Peer writes (`peers.setUsernameActive`, `peers.reorderUsernames`, `peers.setDirectMessages`) | `toggleAddressNameActive`, `reorderAddressNames` (domain account, bot or peer), `updateChannelPaidMessagesStars` | `toggleUsernameIsActive`/`toggleBotUsernameIsActive`/`toggleSupergroupUsernameIsActive`, the matching `reorder*ActiveUsernames`, `setChatDirectMessagesGroup` |

What screen libraries still read straight from TelegramCore, grouped by engine call: `python3 -B tools/loom-telegram-gen/library_inventory.py` (`--json` per library, `--max-lines 300` for the small ones). Move the most common ones here, then delete the libraries that only wrapped them.

## Delivery modes and live updates audit

Every source declares one of four explicit `TelegramReadDelivery` modes on `TelegramReadSource.delivery` (and in `demo.telegram.libraries.json` as `"delivery"`):

| Delivery | `isLive` | `once` | `supportsAsync` | Semantics |
| --- | --- | --- | --- | --- |
| `live` | `true` | `false` | `false` | Continuous reactive subscription backed by `AccountViewTracker`, Postbox `combinedView`, `EngineData.subscribe`, or a live context (`StarsContext`, `PeerStoryListContext`, `ProfileGiftsContext`, `GroupsInCommonContext`, `*StatsContext`). Emits automatically on every change until disposed. |
| `progressive` | `false` | `false` | `true` | Multi-step request that emits intermediate state (e.g., `.loading` or cached local results followed by a final network result) and then completes. |
| `once` | `false` | `true` | `true` | Single-result query. Emits the first value (or `nil` if empty), immediately cancels the signal, and releases its budget slot. |
| `sync` | `false` | `true` | `true` | Synchronous local Postbox/memory lookup that emits once and completes immediately. |

### Round 1 → Round 2 live updates audit

Round 1 exposed 128 sources (62 marked `stream`, 66 `once`/`sync`). Auditing every binding against `TelegramCore` found 7 mislabeled one-shot bugs, 6 one-shot sources with direct live Postbox counterparts, 2 mislabeled network RPCs, and 12 multi-step progressive requests:

| Source(s) | Round 1 | Round 2 | What changed |
| --- | --- | --- | --- |
| `telegram.chats.lastMessages` | bare Postbox view, missing live metadata | **`live`** (upgraded) | Switched to `viewTracker.aroundMessageHistoryViewForLocation` (proper hole handling) and projected `MessageHistoryEntry` so new arrivals, edits (`isEdited`/`editedAt`), deletes, reactions (`reactions`), pins (`isPinned`), and read state (`isRead`) push live. |
| `telegram.chats.list` | bare `engine.messages.chatList` | **`live`** (upgraded) | Switched to `viewTracker.tailChatListView` with full `messageCounters` (`unreadMentionCount`, `unreadReactionCount`, `unreadPollVoteCount`), `isPinned`, `isForum`, and pagination `cursor`. |
| `telegram.calls.current` | broken `stream` (one-shot RPC + tx) | **`live`** (fixed) | Backed by `EngineData.Item.Peer.GroupCallDescription` live Postbox view. |
| `telegram.stickers.isSaved`, `telegram.stickers.isGifSaved` | broken `stream` (one-shot tx) | **`live`** (fixed) | Backed by live `PostboxViewKey.orderedItemList` (`CloudSavedStickers` / `CloudRecentGifs`) + `distinctUntilChanged`. |
| `telegram.bots.recentInline` | broken `stream` (`take(1)` inside engine) | **`live`** (fixed) | Backed by live `PostboxViewKey.orderedItemList(CloudRecentInlineBots)` without `take(1)`. |
| `telegram.stickers.searchPacks`, `telegram.stickers.searchEmojiPacks` | broken `stream` (one-shot tx) | **`live`** (fixed) | Backed by live `PostboxViewKey.itemCollectionInfos` filtered locally on every pack change. |
| `telegram.chats.folders`, `unreadPeerIds`, `localChannelIds`, `pinnedTopics`, `isInCollapsedCommunity`, `communities` | `once` | **`live`** (upgraded) | Re-backed by `updatedChatListFilters`, `viewTracker.tailChatListView` predicates, `messageHistoryThreadIndex`, and `updatedCommunitiesState`. |
| `telegram.chats.onlineCount`, `telegram.chats.searchForumTopics` | mislabeled `stream` | **`once`** (reclassified) | Single server RPCs (`messages.getOnlines`, `channels.getForumTopics`) with no server push invalidation. |
| `messages.load`, `profile.resolveUsername`, `profile.validateUsername`, `stickers.validatePackName`, `stickers.cachedPack`, `stickers.loadPack`, `stickers.search`, `stickers.searchEmoji`, `chats.searchMembers`, `themes.chatThemes`, `themes.list`, `themes.wallpapers` | conflated with `stream` | **`progressive`** (reclassified) | Finite cache-to-network or loading-to-ready requests that emit 1–2 snapshots and complete; they do not stream ongoing mutations. |

### Why remaining non-live sources are not continuous `live`

- **Remote paginated search (`search.messages`, `search.hashtag`, `search.count`, `search.gifs`, `messages.search`, `messages.searchHashtag`, `messages.searchCount`, `feed.search`)**: Telegram's search RPCs return server-evaluated snapshots with opaque pagination cursors; Postbox has no continuous push subscription for arbitrary server search predicates.
- **Transient server checks & link/media resolution (`messages.byLink`, `messages.link`, `messages.download`, `messages.readStats`, `messages.author`, `messages.findAtTime`, `profile.usernameAvailability`, `chats.boostStatus`, `chats.onlineCount`, `chats.members`, `chats.searchForumTopics`, `stories.get`, `stories.link`, `calls.serverTime`, `localization.*`, `gifts.collectible`, `gifts.upgradeAttributes`)**: Backed by one-shot MTProto RPCs with no server invalidation stream.
- **Local one-shot searches (`search.chats`, `chats.searchLocalPeers`, `contacts.search`, `stickers.searchEmojiKeywords`)**: Snapshot queries over Postbox search indexes (`messages.get` also remains an explicit one-shot counterpart to live `messages.watch`).
- **Synchronous in-memory queries (`stories.pendingId`, `messages.locallyDeleted`, `messages.remotelyDeleted`, `messages.lookupCorrelationId`)**: Return immediately without a `Signal`.

## Query catalog (Round 2 highlights)

### Messages (`messages.read`)

| Source | Parameters | Delivery | Notes |
| --- | --- | --- | --- |
| `telegram.chats.lastMessages` | `peerId, count=30` | `live` | Latest messages in chat; updates live on arrival, edit, delete, reaction, pin, read state. |
| `telegram.messages.unread` | `count=30, cursor=nil, folder=nil, folderId=nil, includeMuted=true` | `live` | Incoming messages after each chat's read marker across all visible chats, newest first, paginated. |
| `telegram.messages.history` | `peerId, count=30, cursor=nil` | `live` | Chat history from the newest message back, paginated. |
| `telegram.messages.inRange` | `peerId, from, to, count=50, cursor=nil` | `live` | Messages in Unix timestamp range `[from, to]` inclusive, with cursor pagination. |
| `telegram.messages.forDay` | `peerId, date, tzOffset=0, count=50, cursor=nil` | `live` | Messages for a calendar day (`YYYY-MM-DD`, validated Gregorian) in the given UTC offset (seconds). |
| `telegram.messages.around` | `peerId, messageId, count=30` | `live` | Window centered on `messageId`, returning `earlierCursor` and `laterCursor`. |
| `telegram.messages.pinned` | `peerId, count=50, cursor=nil` | `live` | Pinned messages in chat, paginated. |
| `telegram.messages.thread` | `peerId, threadId, count=30, cursor=nil` | `live` | Reply thread or forum topic messages, paginated. |
| `telegram.messages.threadInfo` | `peerId, threadId` | `live` | Thread/topic title, icon, author, unread counters, read watermarks, closed/hidden flags. |
| `telegram.messages.media` | `peerId, filter="media", count=50, cursor=nil` | `live` | Shared media gallery per chat (`media`, `photos`, `videos`, `files`, `music`, `links`, `voice`, `roundVideos`, `voiceOrVideo`, `gifs`, `polls`, `pinned`, `liveLocations`). |
| `telegram.messages.mediaCounts` | `peerId` | `live` | Counts across every shared-media tag category in a chat. |
| `telegram.messages.unseenCounters` | `peerId` | `live` | Pure read-only counts and lowest message IDs for unread mentions, reactions-to-me, and poll votes. |
| `telegram.messages.unseenMentions` | `peerId, count=30, cursor=nil` | `live` | Unread mention messages in chat (read-only; never clears counters). |
| `telegram.messages.unseenReactions` | `peerId, count=30, cursor=nil` | `live` | Messages with unseen reactions to the current user (read-only; never clears counters). |
| `telegram.messages.top` | `peerId` | `live` | Latest message in chat. |
| `telegram.messages.group` | `messageId` | `live` | All messages in an album / media group. |
| `telegram.messages.byLink` | `link` | `once` | Resolves `t.me/<user>/<msgId>`, `t.me/<user>/<topic>/<msgId>`, or `t.me/c/<id>/<msgId>`. |
| `telegram.messages.activeLiveLocations` | — | `live` | Outgoing active live location messages across chats. |
| `telegram.messages.peerLiveLocations` | `peerId` | `live` | Active live location messages in a specific chat. |
| `telegram.messages.translationAvailability` | `peerId=nil` | `live` | Account-level translation/summarization feature flags plus optional per-chat auto-translate / hidden state. |
| `telegram.messages.summary` | `messageId` | `live` | Cached message summary (`SummarizationMessageAttribute`) and translation (`TranslationMessageAttribute`). |

### Search (`messages.read`, `chats.read`, `stickers.read`)

| Source | Parameters | Delivery | Permission | Notes |
| --- | --- | --- | --- | --- |
| `telegram.search.messages` | `query, filter="all", peerId=nil, count=50, cursor=nil, fromPeerId=nil, minDate=nil, maxDate=nil, scope="everywhere", folderId=nil` | `once` | `messages.read` | In-chat or global search with media/type filters, sender filter, date range, scope (`everywhere`, `channels`, `groups`, `private`, `bots`, `posts`), folder ID, and cursor pagination. |
| `telegram.search.hashtag` | `hashtag, peerId=nil, count=50, cursor=nil` | `once` | `messages.read` | Hashtag search in a chat or globally, with cursor pagination. |
| `telegram.search.count` | `query, filter="all", peerId=nil, fromPeerId=nil, minDate=nil, maxDate=nil` | `once` | `messages.read` | Match count for a filtered message search. |
| `telegram.search.chats` | `query, scope="everywhere"` | `once` | `chats.read` | Local peer/chat search scoped by chat kind. |
| `telegram.search.gifs` | `query, cursor=nil` | `once` | `stickers.read` | GIF search with offset cursor pagination. |

### Chats, folders, threads & unread state (`chats.read`)

| Source | Parameters | Delivery | Notes |
| --- | --- | --- | --- |
| `telegram.chats.list` | `folder="root", count=30, cursor=nil` | `live` | Main or archive chat list with unread/mention/reaction/poll counters and cursors. |
| `telegram.chats.filtered` | `filter="all", folderId=nil, count=30, cursor=nil` | `live` | Filtered chat list (`all`, `archived`, `unread`, `muted`, `unmuted`, `bots`, `users`, `contacts`, `nonContacts`, `groups`, `channels`, `folder`) with cursor pagination. |
| `telegram.chats.folderChats` | `folderId, count=30, cursor=nil` | `live` | Live chats matching a chat folder ID (reacts to both folder edits and chat updates). |
| `telegram.chats.folders` / `watchFolders` / `folderStatus` | — | `live` | Chat folders with categories, exclusion flags, pinned/included/excluded peer IDs. |
| `telegram.chats.unreadSummary` | — | `live` | Global unread message and chat counts (filtered and raw). |
| `telegram.chats.peerUnread` | `peerId` | `live` | Per-chat unread count, marked-unread, mute state, and unseen mentions/reactions/poll votes. |
| `telegram.chats.threads` | `peerId, isMonoforum=false` | `live` | Forum topics or monoforum threads for a peer. |
| `telegram.chats.pinnedIds` | `folder="root"` | `live` | Pinned chat peer IDs in `root` or `archive`. |
| `telegram.chats.communitiesState` | — | `live` | Communities state and IDs. |
| `telegram.chats.members` | `peerId, filter="recent", query=nil, offset=0, count=50, cursor=nil` | `once` | Group/channel members with role (`creator`, `admin`, `member`, `restricted`, `banned`), custom rank, join timestamp, presence, and search/offset pagination. |

### Profile, presence, contacts, stickers, stories, stars, gifts, calls, saved tags & stats

| Domain | Sources | Permission | Delivery |
| --- | --- | --- | --- |
| Profile & presence | `profile.peer`, `profile.self`, `profile.info(peerId)`, `profile.presence(peerId)`, `profile.commonChats(peerId, count=50)` | `profile.read` | `live` |
| Contacts | `contacts.list`, `contacts.withPresence`, `contacts.page(count=50, cursor=nil, withPresence=false)`, `contacts.closeFriends`, `contacts.topIds` | `contacts.read` | `live` |
| Stickers, emoji & GIFs | `stickers.packs`, `stickers.saved`, `stickers.recent`, `stickers.savedGifs`, `stickers.featuredPacks`, `stickers.emojiCategories(kind="emoji")`, `stickers.isSaved`, `stickers.isGifSaved`, `stickers.searchPacks`, `stickers.searchEmojiPacks` | `stickers.read` | `live` |
| Stories | `stories.subscriptions`, `stories.peerActive(peerId)`, `stories.peerPinned(peerId)`, `stories.peerArchive(peerId)`, `stories.peerStats(peerId)` | `stories.read` | `live` |
| Stars (read-only balance) | `stars.balance()` | `stars.read` | `live` |
| Gifts (cosmetic profile read) | `gifts.catalog`, `gifts.peer(peerId, filter="all", sort="date", count=36)`, `gifts.peerCount(peerId)` | `gifts.read` | `live` |
| Calls | `calls.history(scope="all", count=30, cursor=nil)`, `calls.current(peerId)` | `calls.read` | `live` |
| Saved Messages tags | `savedMessages.tags()`, `savedMessages.tagCounts()`, `savedMessages.messages(tag=nil, count=30, cursor=nil)` | `messages.read` | `live` |
| Admin statistics (gated on `canViewStats`) | `stats.canView(peerId)`, `stats.channel(peerId)`, `stats.group(peerId)`, `stats.message(messageId)` | `stats.read` | `live` |

### Examples

```loom
import telegram

state peerId = "peer:2:42"
state day = "2026-11-23"
state dayPage = nil from telegram.messages.forDay(peerId: peerId, date: day, tzOffset: 14400, count: 50)
state pinned = nil from telegram.messages.pinned(peerId: peerId, count: 20)
state photos = nil from telegram.messages.media(peerId: peerId, filter: "photos", count: 50)
state unseen = nil from telegram.messages.unseenCounters(peerId: peerId)
state unreadChats = nil from telegram.chats.filtered(filter: "unread", count: 30)
state admins = nil from telegram.chats.members(peerId: peerId, filter: "admins", count: 50)
state savedTags = [] from telegram.savedMessages.tags()
state savedStarred = nil from telegram.savedMessages.messages(tag: "⭐", count: 30)
state eligibility = nil from telegram.stats.canView(peerId: peerId)
state channelStats = nil from telegram.stats.channel(peerId: peerId)
```

## Source contract, cursors, rate limits, and lifetime

The engine-facing switches and selected record projections are generated by [tools/loom-telegram-gen](./) from SwiftSyntax declarations and an explicit binding table. Loom labels document positional arguments and can be omitted. Optional trailing parameters have defaults.

Opaque IDs and cursor tokens are strings; pass them back unchanged:
- Peer / message / media IDs: `peer:<ns>:<id>`, `message:<pns>:<pid>:<mns>:<mid>`, `media:<ns>:<id>` (secret-chat namespaces rejected).
- Message history cursors: `m:<pns>:<pid>:<mns>:<mid>:<timestamp>`.
- Chat list cursors: `c:<pns>:<pid>:<pinIndex|-1>:<mns>:<mid>:<timestamp>`.
- Search cursors: bounded backend LRU tokens `s:<n>` (capacity 32 per backend) referencing `SearchMessagesState` for the same query and scope.
- Calendar dates: `YYYY-MM-DD` (validated Gregorian calendar `1970-01-01`..`2099-12-31`), paired with `tzOffset` in `-43200...50400`.
- Message links: `t.me/<username>/<msgId>`, `t.me/<username>/<topicId>/<msgId>`, `t.me/c/<channelId>/<msgId>`, or `https://t.me/...`.
- Reaction keys: `"stars"`, `"custom:<int64>"`, or non-empty emoji string.
- Bounded counts use `1...200`, offsets `0...100000`, strings at most 1,024 UTF-8 bytes, cursors at most 128 printable ASCII bytes, and array inputs at most 200 values.

A host creates one `TelegramReadLibrary.make(backend:grants:limits:)` session per document. The app-side entry point is `AccountContext.telegramReadLibraries(grants:)`. Normal startup and screens that do not `import telegram` perform zero Telegram read-library registrations. The app adapter waits for Hidden Chats visibility to load.

With the private space locked, reads exclude hidden peer and message IDs from arguments, results, and typed pagination cursors. Cross-chat search pages retain their opaque continuation token and omit the unfiltered total. Chat-scoped search also omits the total when it includes history migrated from a hidden chat. Cross-chat aggregates that cannot be filtered, such as the account unread summary and Saved Messages tag totals, return `nil`. Saved Messages tag labels and visible Saved Messages rows remain available. The library redacts the common-chat count from profile results.

While the private space is unlocked, the app pauses account reads and publishes `{status: "suspended", reason: "Hidden Chats is unlocked"}`. The gallery displays that reason. Active sources discard buffered updates and refresh when visibility changes. A pending one-shot can deliver its result after the private space closes.

Loom's access level rejects `.untrusted` documents. `.app` gets every advertised source; `.user` gets only explicitly granted categories (default empty).

Per-document rate limiting protects both subscription starts and live update frequency (`TelegramReadLimits`):
- **Start budget**: 12 concurrent active subscriptions, 24-start burst, replenished at 6 starts/second.
- **Live update coalescing**: 16-update burst per live subscription, replenished at 30 updates/second. When a live view emits faster than the rate limit (e.g., initial sync storm), intermediate snapshots coalesce on a trailing-edge timer so the latest state is never dropped, and disposal cancels any pending timer immediately.
- **Off-main delivery**: Backend signals project off the main thread and invoke `LoomRuntime`'s emitter directly, enabling `LoomRuntime.publishOffMain` keyed list diffing for large `LazyVStack` views while keeping synchronous main-thread test delivery intact.

| Source state | Transition |
| --- | --- |
| Awaiting visibility | The app backend waits for a visibility result before starting an engine read. |
| Private space unlocked | The adapter cancels the current engine read and publishes the suspension reason. |
| Visibility changes | The adapter discards queued updates from the old read and restarts with the current visibility. |
| Active | A valid, authorized call holds one budget slot and owns one backend cancellation. |
| Coalescing (live) | Updates beyond `updateBurst` / `updatesPerSecond` overwrite the pending slot and flush on the trailing edge. |
| Completed or superseded | Pending coalesced timers are cancelled, the budget slot is released once, and late emissions are suppressed. |
| Screen released | The runtime disposes every outstanding source. |

## Pagination

Every list source that can page takes the same two arguments and returns the same page record:

- Arguments: `count` (page size, default 30 unless the table says otherwise, `1...200`) and `cursor` (an opaque string, `nil` for the first page). Pass a page's `nextCursor` back unchanged as `cursor` to get the page after it. A cursor is valid only for the source and arguments that produced it.
- Result: `items` (the rows), `nextCursor` (a string exactly when another page exists, otherwise `nil`), `hasEarlier` (true when `nextCursor` is set; history pages go from newest to oldest, so the next page holds earlier rows) and `hasLater` (true when rows exist before this page). Sources keep their extra fields: search pages also have `messages` and `totalCount`, member pages `hasMore` and `nextOffset`, chat pages `isLoading`.
- The library fills `items`, `nextCursor`, `hasEarlier` and `hasLater` for every source with a `cursor` argument, so an add-on can test `page.nextCursor != nil` everywhere.

| Sources | Cursor kind |
| --- | --- |
| `chats.list`, `chats.filtered`, `chats.folderChats` | chat cursor `c:…` |
| `messages.unread`, `messages.history`, `messages.inRange`, `messages.forDay`, `messages.pinned`, `messages.thread`, `messages.media`, `messages.unseenMentions`, `messages.unseenReactions`, `messages.unseenReplies`, `messages.linkPreviews`, `messages.window`, `savedMessages.messages`, `calls.history` | message cursor `m:…` |
| `search.messages`, `search.hashtag`, `search.ranked`, `search.gifs`, `messages.reactors`, `stars.transactions` | search or server token |
| `chats.members`, `contacts.page` | offset token `o:<n>` |

Sources that return one bounded list without a cursor (`contacts.list`, `chats.peers`, `chats.threads`, `gifts.peer`, `stories.peerPinned`, `stories.peerArchive`, `profile.commonChats`, sticker lists) return at most 200 rows. `messages.around` and `messages.window` move in both directions with `earlierCursor` and `laterCursor`.

### Loading more in an add-on

Keep the cursor and the rows in their own slots. The source restarts when `cursor` changes, `on change` appends the new page, and `.loadMore` on the scroll view asks for the next page when the user nears the end:

```loom
import telegram

state cursor = nil
state page = nil from telegram.messages.unread(count: 30, cursor: cursor)
state rows = []

func merged(old, items) = old + filter(items, item => !contains(map(old, row => row.id), item.id))

on change(name) {
    if name == "page" && page != nil && page.items != nil {
        rows = cursor == nil ? page.items : merged(rows, page.items)
    }
}

on loadMore(id) {
    if page != nil && page.nextCursor != nil { cursor = page.nextCursor }
}

ScrollView {
    List { for m in rows key m.id { Text(m.text).padding(8).fillWidth() } }
}.loadMore(id: "unread", hasMore: page != nil && page.nextCursor != nil, token: count(rows)).grow()
```

- Only the newest page's source runs. Setting `cursor = nil` reloads from the first page and replaces `rows`, which also picks up rows that arrived at the top.
- `merged` skips rows that are already loaded, so a live update of the current page does not duplicate rows.
- A page that is not a page (`nil`, or a status record such as `{status: "suspended"}`) has no `items`; keep the rows you have.
- Tests drive it with `handle("loadMore", args: ["unread"])`. `LoomTelegramShowcaseTests.testUnreadPagingPatternLoadsEveryPageOnceThroughLoadMore` pages through 45 mock messages this way.

### Unread messages

`telegram.messages.unread(count=30, cursor=nil, folder=nil, folderId=nil, includeMuted=true)` (`messages.read`, `live`) returns incoming messages after each chat's read marker, newest first, across every visible chat with an unread counter: both the main list and the archive when `folder` is `nil`, one of them with `folder: "root"` or `"archive"`, or one chat folder with `folderId`. Hidden chats and secret chats are never included. `includeMuted: false` leaves out muted chats. Forum topics use each topic's own read marker. The page updates when a message arrives or a chat is read; when a chat's newest unread messages are not stored yet, the app loads that history for the first page and updates it. Every row has `isIncoming: true` and `isRead: false`.

`isRead` on message records follows the app: an incoming message is read when the chat's read marker has passed it, an outgoing one when the other side has read it. Chat history sources (`chats.lastMessages`, `messages.history`, `messages.inRange`, `messages.forDay`, `messages.around`, `messages.window`, `messages.pinned`, `messages.media`, `savedMessages.messages`) report it this way. Topic and thread pages (`messages.thread`), single messages and search results (`messages.get`, `messages.watch`, search pages, events) report `isRead: false` for incoming messages, so use `messages.unread` or a chat history source to decide what is unread.

## Record fields

A missing optional field has value `nil`. Timestamps use Unix seconds. Collection projections are bounded to 200 entries.

| Record | Fields |
| --- | --- |
| Peer | `id`, `kind` (`user`, `bot`, `group`, `channel`, `community`), `title`, `username`, `avatars` |
| Peer info | `peer`, `bio`, `memberCount`, `adminCount`, `isVerified`, `isPremium`, `isScam`, `isFake`, `isSupport`, `isBot`, `isForum`, `isCreator`, `isAdmin`, `isContact`, `canViewStats`, `canViewMembers`, `isMuted`, `autoTranslateEnabled`, `translationHidden`, `commonGroupCount`, `pinnedMessageId`, `linkedDiscussionPeerId`, `personalChannelId`, `starGiftsCount`, `birthday`, `presence`, `storyStats` |
| Presence | `status` (`online`, `lastSeen`, `recently`, `lastWeek`, `lastMonth`, `offline`, `unknown`), `isOnline`, `lastSeenAt`, `isHidden` |
| Message | `id`, `peerId`, `author`, `text`, `timestamp`, `isIncoming`, `isRead`, `isEdited`, `editedAt`, `isPinned`, `replyToMessageId`, `threadId`, `replyCount`, `groupingKey`, `views`, `forwards`, `reactions` (`[{reaction, count, isSelected}]`), `hasTranslation`, `hasSummary`, `media` |
| Chat list page | `items`, `hasEarlier`, `hasLater`, `isLoading`, `nextCursor` |
| Chat or forum row | `id`, `peerId`, `peer`, `title`, `lastMessageTimestamp`, `unreadCount`, `isUnread`, `isMuted`, `isPinned`, `isForum`, `unreadMentionCount`, `unreadReactionCount`, `unreadPollVoteCount`, `cursor` |
| Chat folder | `id`, `title`, `emoticon`, `categories`, `excludeMuted`, `excludeRead`, `excludeArchived`, `isShared`, `pinnedPeerIds`, `includePeerIds`, `excludePeerIds` |
| Member | `peer`, `role` (`creator`, `admin`, `member`, `restricted`, `banned`), `rank`, `joinedAt`, `presence` |
| Page | `items`, `hasEarlier`, `hasLater`, `nextCursor` |
| Search page | `messages`, `totalCount`, `isComplete`, `nextCursor` |
| Unseen counters | `unreadMentions`, `unreadReactions`, `unreadPollVotes`, `firstMentionId`, `firstReactionId`, `firstPollVoteId` |
| Call item | `id`, `peerId`, `peer`, `timestamp`, `isIncoming`, `isVideo`, `duration`, `discardReason`, `count`, `messageIds` |
| Saved tag | `reaction`, `title`, `count`, `file` |
| Stars balance | `amount` (Int64 string), `nanos`, `isPending`, `isLoading` |
| Profile gift | `gift`, `fromPeer`, `date`, `text`, `isSavedToProfile`, `isPinned`, `number`, `canUpgrade` |
| Translation availability | `manualEnabled`, `autoEnabled`, `summaryEnabled`, `peerAutoTranslate`, `peerTranslationHidden` |
| Message summary | `messageId`, `hasSummary`, `summaryText`, `summaryFromLang`, `hasTranslation`, `translationText`, `translationToLang` |
| Channel / Group / Message stats | Period timestamps, `StatsValue` pairs (`{current, previous}`), top posters/admins/inviters, post interactions, view/forward/reaction counters. |
| Media | `kind` (`photo` or `file`), `id`, `resourceId`, `image`, `mimeType`, `representations` (`[{resourceId, width, height}]`); a file also has `fileKind` (`document`, `voice`, `round`, `video`, `gif`, `sticker` or `audio`), `fileName` (up to 256 characters, or nil) and `duration` (whole seconds, or nil) |
| Sticker pack | `id`, `title`, `name`, `count`. Sticker items have `id` and `file`. |
| Story | `id`, `timestamp`, `expiresAt`, `text`, `isPinned`, `isPublic`, `isExpired`, `media`, `myReaction` |
| Gift | `kind`, `id`, `title`, `media`, `slug`, `number` |
| Theme / Reaction | Unchanged from Round 1. |

## Round 3: Event streams, confirmed writes, power queries, performance & ergonomics

### Event streams (`telegram.events.*`, 9 live streams)

Available both as foreground live `state ... from telegram.events.*` sources and as background plugin extension points in `plugin.json` (`newMessage`, `messageEdit`, `messageDelete`, `reaction`, `readState`, `typing`, `chatListChange`, `call`, `storyPosted`, with optional `filter`).

| Stream | Parameters | Permission | Coalescing & Payload |
| --- | --- | --- | --- |
| `telegram.events.onNewMessage` | `filter="all", peerId=nil, incomingOnly=nil, hasMedia=nil, query=nil, minLength=nil` | `messages.read` | `NewMessageEvent` (`seq`, `timestamp`, `peerId`, `messageId`, `message`, `isIncoming`, `isMention`, `isReply`, `hasMedia`, `coalescedCount`). Filters: `all`, `incoming`, `outgoing`, `mentions`, `replies`, `media`, `text`, `private`, `groups`, `channels`, `bots`. |
| `telegram.events.onEdit` | `peerId=nil` | `messages.read` | `EditEvent` (`seq`, `peerId`, `messageId`, `message`, `previousText`, `editedAt`, `coalescedCount`). |
| `telegram.events.onDelete` | `peerId=nil` | `messages.read` | `DeleteEvent` (`seq`, `peerId`, `messageIds`, `isLocal`, `coalescedCount`); trailing-edge coalescing unions `messageIds`. |
| `telegram.events.onReaction` | `peerId=nil, messageId=nil` | `messages.read` | `ReactionEvent` (`seq`, `peerId`, `messageId`, `reactions`, `added`, `removed`, `actorPeerId`, `coalescedCount`). |
| `telegram.events.onReadState` | `peerId=nil` | `chats.read` | `ReadStateEvent` (`seq`, `peerId`, `maxIncomingReadId`, `maxOutgoingReadId`, `unreadCount`, `isMarkedUnread`, `coalescedCount`). |
| `telegram.events.onTyping` | `peerId=nil` | `chats.read` | `TypingEvent` (`seq`, `peerId`, `activities`, `activeCount`, `coalescedCount`). |
| `telegram.events.onChatListChange` | `folder=nil` | `chats.read` | `ChatListChangeEvent` (`seq`, `folder`, `changeKind`, `peerIds`, `unreadSummary`, `coalescedCount`); trailing-edge coalescing unions `peerIds`. |
| `telegram.events.onCall` | `scope="all"` | `calls.read` | `CallEvent` (`seq`, `peerId`, `callId`, `state`, `isIncoming`, `isVideo`, `isGroup`, `duration`, `participantCount`). Scopes: `all`, `incoming`, `missed`, `group`. |
| `telegram.events.onStoryPosted` | `peerId=nil` | `stories.read` | `StoryPostedEvent` (`seq`, `peerId`, `peer`, `storyId`, `story`, `isCloseFriends`, `isPinned`). |

Event bus invariants (`TelegramEventBus`):
- **Hidden & secret chats filtered before sequencing**: events referencing hidden peers or secret-chat namespaces are dropped before per-subscriber `seq` increments, preventing sequence-gap inference.
- **Private space suspension**: unlocking Hidden Chats discards buffered coalesced events and emits `{status: "suspended", reason: "Hidden Chats is unlocked"}`.
- **Per-plugin limits (`TelegramEventLimits`)**: plugin defaults cap `maxActiveStreams = 6`, `burst = 8`, `eventsPerSecond = 4`, `maxEventsPerMinute = 120`, `coalesceWindow = 0.25 s`, `maxPayloadBytes = 64 KiB`.

### Confirmed writes (`telegram.write.*`, 31 async operations)

Every write is an `async` function invoked with `await telegram.write.<op>(...)`. Every write MUST pass through `TelegramWriteBroker` and an explicit user confirmation sheet rendered by the app (`plugin.writeConfirm.loom` at `trust: .app`) — **a plugin can never auto-confirm or forge a `TelegramWriteConfirmationReceipt`** (its initializer is `fileprivate` and requires a matching structural proposal digest and the broker's unique `TelegramWriteHostAuthority`).

| Write operation | Parameters | Permission | Confirmation preview | Undoable |
| --- | --- | --- | --- | --- |
| `telegram.write.sendText` | `peerId, text, replyToMessageId=nil, threadId=nil, silent=false` | `messages.write` | Exact message text + resolved target chat + reply/silent flags | Yes (deletes sent message) |
| `telegram.write.reply` | `peerId, replyToMessageId, text, threadId=nil, silent=false` | `messages.write` | Exact reply text + target chat + replied-to message ID | Yes (deletes sent reply) |
| `telegram.write.forward` | `fromPeerId, messageIds, toPeerId, hideAuthor=false, silent=false` | `messages.write` | Source chat, message count, destination chat, author flag | Yes (deletes forwarded copies) |
| `telegram.write.react` | `messageId, reaction, remove=false` | `messages.write` | Message ID, reaction key, add/remove action | Yes (restores previous reaction) |
| `telegram.write.markRead` | `peerId, maxMessageId=nil` | `messages.write` | Target chat + max read message watermark | No |
| `telegram.write.saveDraft` | `peerId, text, replyToMessageId=nil, threadId=nil` | `messages.write` | Exact draft text (or clear draft notice) + target chat | Yes (restores prior draft) |
| `telegram.write.pin` | `peerId, messageId, silent=false, bothSides=true` | `messages.write` + admin | Target chat, message ID, notify/both-sides flags (`ERR_ADMIN_REQUIRED` if not admin) | Yes (restores prior pin state) |
| `telegram.write.unpin` | `peerId, messageId` | `messages.write` + admin | Destructive confirmation; target chat + message ID (`ERR_ADMIN_REQUIRED` if not admin) | Yes (re-pins message) |
| `telegram.write.addToFolder` | `folderId, peerId` | `chats.write` | Folder ID + target chat | Yes (removes from folder) |
| `telegram.write.mute` | `peerId, durationSeconds=nil` | `chats.write` | Target chat + mute duration or forever | Yes (restores prior mute timer) |
| `telegram.write.unmute` | `peerId` | `chats.write` | Target chat | Yes (restores prior mute timer) |
| `telegram.write.scheduleMessage` | `peerId, text, scheduleAt, replyToMessageId=nil, threadId=nil, silent=false` | `messages.write` | Exact scheduled text + target chat + formatted scheduled timestamp | Yes (deletes scheduled message) |
| `telegram.write.createPoll` | `peerId, question, options, anonymous=true, multipleAnswers=false, quizCorrectOption=nil, threadId=nil` | `messages.write` | Exact poll question + numbered options + poll mode | Yes (deletes created poll) |
| `telegram.write.undo` | `undoToken` | Original write's permission | Destructive confirmation describing original write to revert | No (single-use, 5-min TTL) |

Write operations are declared in `tools/loom-telegram-gen/writes.py` and generated like reads: the generator checks each engine binding against the pinned TelegramCore, emits `TelegramWriteOperation` with its parameters, permission, admin right, own-message check, preview sentence and undo flag, and emits the app backend that calls TelegramEngine. TelegramEngine methods that change the account, delete chats or history, moderate other people, share access links, join chats or spend money are listed as excluded in the same file with a reason; the tables at the end of this page show every bound and excluded method. The original 14 operations keep their hand-written backends; the 17 generated ones are listed under **Confirmed write operations** below.

Generated writes check more before the sheet opens: `editMessage`, `deleteMessages` and `closePoll` accept only your own outgoing messages and show their current text; chat info and topic writes require the matching admin right (`changeInfo`, `manageTopics`, `pinMessages`); destructive writes (`deleteMessages`, `closePoll`, `unpinAllMessages`) are marked destructive and never offer undo. Undo restores the previous state the backend captured (archive, pin, unread mark, folder membership, title, description, contact name, topic state, edited text).

The Telegram app currently supports undo for messages and polls created by the broker while their returned IDs remain available. The mock engine also exercises undo for drafts, reactions, pin state, folders and mute settings. Forwarding requires a backend that can present and verify the forwarded content. The Telegram app currently declines that request.

Write safety guarantees:
- **Foreground only**: background handlers receive `ERR_CONFIRMATION_UNAVAILABLE`.
- **Fail closed**: missing confirmer or invalid/mismatched receipt rejects without touching the backend.
- **Hidden/secret chats & private space**: rejected with `ERR_HIDDEN_PEER`, `ERR_SECRET_CHAT_FORBIDDEN`, or `ERR_PRIVATE_SPACE_SUSPENDED`.
- **Rate limits and cancel cooldown (`TelegramWriteLimits`)**: a shared per-plugin limit across sessions, with a burst of 3, 0.2 writes/s, one pending confirmation and a 2-second cooldown after cancellation. Approval expires after 45 seconds. Grants and visibility are checked again before execution.
- **Write journal (`TelegramWriteJournal`)**: records every decision (`executed`, `cancelled`, `denied`, `rateLimited`, `failed`, `undone`) and mirrors into `LoomPluginRegistry`'s access journal.

### Power queries (13 new queries + sliding pagination window)

| Source | Parameters | Delivery | Permission | Notes |
| --- | --- | --- | --- | --- |
| `telegram.analytics.messageStats` | `peerId, from=nil, to=nil, maxMessages=2000, topWordsLimit=20` | `once` | `messages.read` | Computed off-main (`TelegramMessageAnalyticsEngine`) with hard caps (5,000 messages, 50 top words): `countsByDay`, `countsByHour`, `countsBySender`, stop-word-filtered `topWords`, `mediaBreakdown`, `computeMs`, `truncated`. |
| `telegram.search.ranked` | `query, peerIds=nil, filter="all", minDate=nil, maxDate=nil, count=30, cursor=nil` | `once` | `messages.read` | Off-main BM25 + exact-phrase + recency + title boost ranking across chats (hard 10,000 scan cap) with highlighted snippets; hidden chats excluded and `totalScanned` redacted. |
| `telegram.messages.context` | `peerId, messageId, before=10, after=10` | `live` | `messages.read` | Exact `n` messages before and after `messageId` (each capped 0…50) plus `earlierCursor`/`laterCursor`. |
| `telegram.messages.threadTree` | `peerId, rootMessageId, maxDepth=4, maxNodes=100` | `live` | `messages.read` | Cycle-safe BFS reply tree (`TelegramThreadTreeBuilder`) with `depth` 1…8 and `maxNodes` 1…200 caps. |
| `telegram.messages.reactors` | `messageId, reaction=nil, count=50, cursor=nil` | `once` | `messages.read` | "Who reacted" paginated peer list (`peer`, `reaction`, `timestamp`, `isMyReaction`, `isPaidStars`). |
| `telegram.messages.readReceipts` | `messageId` | `once` | `messages.read` | Per-peer read receipt timestamps where available (`available`, `totalReadCount`, `reactionCount`, `receipts`). |
| `telegram.messages.linkPreviews` | `peerId, messageId=nil, count=30, cursor=nil` | `live` | `messages.read` | Extracted `Webpage` link previews (`url`, `displayUrl`, `siteName`, `title`, `description`, `type`, `image`, `author`). |
| `telegram.messages.window` | `peerId, anchorId=nil, count=50, cursor=nil, direction="around"` | `live` | `messages.read` | Sliding pagination window (`windowStart`, `windowEnd`, `totalKnown`, `hasEarlier`, `hasLater`, `earlierCursor`, `laterCursor`). |
| `telegram.profile.similarity` | `peerId, count=20` | `once` | `profile.read` | Common chats + similar channels/peers (`commonChatCount` redacted when hidden chats exist). |
| `telegram.profile.usernames` | `peerId` | `live` | `profile.read` | Primary and active/editable/collectible usernames for a peer. |
| `telegram.profile.collectibleUsername` | `username` | `once` | `profile.read` | Public Fragment collectible username purchase metadata (`purchaseDate`, `currency`, `amount`, `cryptoCurrency`, `url`). |
| `telegram.chats.boostsAndPremium` | `peerId` | `live` | `chats.read` | Public boost level, boost counts, next-level threshold, `boostedByMe`, `isPremium`, `premiumAudiencePercent`, `requiresPremiumToMessage`. |
| `telegram.messages.translate` | `messageId, toLang, tone="neutral"` | `once` | `messages.read` | Message translation hook (cached attribute + engine translation fallback; tones: `neutral`, `formal`, `casual`). |
| `telegram.messages.summarize` | `messageId, toLang=nil` | `once` | `messages.read` | Message AI summarization hook (cached `SummarizationMessageAttribute` + engine hook). |

### Performance architecture

- **Shared subscription hub (`TelegramSharedSubscriptionHub`)**: deduplicates identical live `(source, rawArgs, visibilityScope)` subscriptions across plugins and screens (`upstreamStartCount == 1` for N subscribers), replays the latest snapshot to late joiners via lazy delta materialization (avoiding O(N) CoW copies on active streams), and disposes upstream when the last subscriber cancels.
- **Direct incremental keyed list ops (`LoomCall.applyListOps` / `TelegramIncrementalBackend`)**: delivers `.insert`, `.patch`, `.update`, `.remove`, `.move` `[LoomListOp]` deltas directly into `LoomRuntime.applyListOps` for trusted app documents. Plugin sessions use filtered, size-checked snapshots.
- **Per-plugin memory caps (`TelegramPluginMemoryTracker` + `TelegramValueSizer`)**: early-abort bounded byte estimation enforcing both `maxPayloadBytes` (256 KiB per emission) and `maxRetainedBytes` (512 KiB per plugin session), failing with `ERR_MEMORY_CAP_EXCEEDED` and quarantining misbehaving plugins.

### Developer ergonomics

- **Typed catalog & autocomplete metadata (`TelegramAPICatalog` & `demo.telegram.libraries.json`)**: documents 28 typed record schemas, all 220 functions with `summary`, typed `params`, `returnType`, `examples`, `permission`, `requiresConfirmation`, and `errorCodes`, plus `TelegramAPICatalog.exportJSON()`. `LoomCompletion.complete` and `LoomCompletion.signature` support multi-segment dotted prefixes (`telegram.events.`, `telegram.write.`, `telegram.analytics.`) and include per-function `summary`.
- **Mock-engine fixtures (`TelegramMockFixtures` & `TelegramMockEngine`)**: ready-to-use `.standard()`, `.empty()`, `.highVolume(messageCount:)`, `.withHiddenChats(_:isPrivate:)`, and `.scenario(_:)` presets plus `TelegramMockConfirmer` and incremental push helpers for plugin authors.
- **Structured error codes (`TelegramAPIErrorCode`, 17 codes)**: `ERR_PERMISSION_DENIED`, `ERR_INVALID_ARGUMENTS`, `ERR_RATE_LIMITED`, `ERR_BUDGET_EXCEEDED`, `ERR_MEMORY_CAP_EXCEEDED`, `ERR_PRIVATE_SPACE_SUSPENDED`, `ERR_HIDDEN_PEER`, `ERR_SECRET_CHAT_FORBIDDEN`, `ERR_ADMIN_REQUIRED`, `ERR_CONFIRMATION_REQUIRED`, `ERR_CONFIRMATION_CANCELLED`, `ERR_CONFIRMATION_UNAVAILABLE`, `ERR_CONFIRMATION_EXPIRED`, `ERR_UNDO_UNAVAILABLE`, `ERR_NOT_FOUND`, `ERR_FEATURE_UNAVAILABLE`, `ERR_BACKEND_FAILED`.
- **Example Round 3 plugin**: [tools/loom-plugins/smart-assistant](../loom-plugins/smart-assistant) combines filtered background event handlers (`newMessage` with `filter: "mentions"`, `reaction`), off-main analytics (`telegram.analytics.messageStats`), live events (`telegram.events.onReaction`), and app-confirmed writes (`sendText`, `saveDraft`, `mute`, `undo`) with `try`/`catch` error-code handling.

## Async/await readiness

`TelegramReadSource` separates continuous live streams (`delivery == .live`, `preferredInvocationKind == .source`) from one-shot, sync, and progressive queries (`supportsAsync == true`, `preferredInvocationKind == .async`), while all 31 `telegram.write.*` operations are declared `kind: .async` in both `TelegramReadLibrary.declaration` and `demo.telegram.libraries.json` (`LoomLibraryManifest` supports `"async"`). `TelegramReadLibrary.fetchOnce(_:values:backend:trust:grants:limits:)` provides callback and Swift `async/await` one-shot execution for hosts.

`telegram.messages.recent(count:)` follows text messages across up to ten recent, visible dialogs, including archived dialogs. It returns newest first, defaults to 40, and uses the `messages.read` grant and Hidden Chats visibility policy. It returns read and unread messages alike; for unread messages use `telegram.messages.unread`.

## Verification and performance

```sh
tools/loom-telegram-gen/test
nice -n 10 swift test --disable-sandbox --package-path packages/LoomTelegramAPI -j 4 -Xswiftc -num-threads -Xswiftc 4
nice -n 10 swift test --disable-sandbox --package-path packages/LoomPlugins -j 4 -Xswiftc -num-threads -Xswiftc 4
nice -n 10 swift test --disable-sandbox --package-path packages/LoomCompilerXPC -j 4 -Xswiftc -num-threads -Xswiftc 4
```

Set `TELEGRAM_ENGINE_SOURCES` to a matching `TelegramCore/Sources` or `TelegramCore/Sources/TelegramEngine` directory when the worktree has no initialized `telegram-ios` submodule. `tools/loom-telegram-gen/run --check` verifies all generated outputs.

Measured on Round 3 (`LoomTelegramAPITests` + `LoomTelegramRound3Tests`, 220 functions, mounted 10,000-message keyed `LazyVStack` `LoomView`, hardware instruction counts via `thread_selfcounts` and memory via `task_vm_info.phys_footprint` / `TelegramValueSizer`):

| Benchmark | Debug (`-Onone`) | Release (`-O`) |
| --- | ---: | ---: |
| Library registration (220 functions, cold) | 1.010 ms | 0.470 ms |
| Library registration (warm mean ×1,000) | 0.082 ms | 0.054 ms |
| 10k-message live view: full-snapshot append 1 | 0.928 ms / 9.51M insns | 0.590 ms / 2.49M insns |
| 10k-message live view: incremental `LoomListOp` `.insert` (steady) | 0.445 ms / 6.24M insns | 0.222 ms / 2.18M insns |
| 10k-message live view: full-snapshot edit 1 | 0.520 ms / 6.47M insns | 0.391 ms / 2.47M insns |
| 10k-message live view: incremental `LoomListOp` `.patch` | **0.181 ms / 1.43M insns** | **0.097 ms / 0.37M insns** |
| 10k-message live view: full-snapshot delete 1 | 0.504 ms / 7.61M insns | 0.170 ms / 1.66M insns |
| 10k-message live view: incremental `LoomListOp` `.remove` | 0.348 ms / 5.20M insns | 0.157 ms / 1.82M insns |
| 10k-message live view: incremental `LoomListOp` `.move` | 0.212 ms / 3.59M insns | 0.127 ms / 1.69M insns |
| `phys_footprint` delta across 5 incremental ops on 10k view | +480.0 KB | +480.0 KB |
| Shared hub dedupe (10 plugins on identical live query) | 1 upstream (`dedupeHits = 9`) | 1 upstream (`dedupeHits = 9`) |
| Non-`import telegram` document | 0 registrations | 0 registrations |

Screens that do not `import telegram` never construct `TelegramReadLibrary` and incur zero registration or runtime cost.
