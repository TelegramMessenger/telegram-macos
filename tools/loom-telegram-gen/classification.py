READ = {
    "AccountData": "observeAvailableColorOptions shortcutMessageList",
    "Agent": "providers settings settingsUpdates cachedSettings",
    "Calls": "getCurrentGroupCall getGroupCallParticipants checkGroupCall cachedGroupCallDisplayAsAvailablePeers updatedCurrentPeerGroupCall getAudioBroadcastDataSource getAudioBroadcastPart getVideoBroadcastPart serverTime requestStreamState getGroupCallPersistentSettings",
    "Contacts": "",
    "EngineData": "get subscribe",
    "Feed": "addedFeedContext forYouFeedContext",
    "HistoryImport": "getInfo checkPeerImport",
    "Localization": "getCountriesList suggestedLocalizationInfo currentlySuggestedLocalization requestLocalizationPreview",
    "Messages": """searchStickers callList peerThreads activeLiveLocationMessages topPeerActiveLiveLocationMessages
        messageReadStats getPreparedInlineMessage sparseMessageList sparseMessageCalendar
        messageReactionList pollResults earliestUnseenPersonalMentionMessage earliestUnseenPersonalReactionMessage
        earliestUnseenPollVoteMessage getAIComposeToneExample getTranscriptionModels getAttachMenuBot attachMenuBots
        attachMenuBotsUpdates getBotApp findRandomMessage failedMessageGroup getRelativeUnreadChatListIndex
        pendingStoryUploadStatuses allStoriesUploadEvents allStoriesUploadProgress checkStoriesUploadAvailability
        storyViewList savedMessagesPeerListHead searchLocalSavedMessagesPeers groupCallMessages
        unsentAndFailedMessageResources outgoingMessageWithChatContextResult""",
    "Notices": "getServerProvidedSuggestions getPeerSpecificServerProvidedSuggestions",
    "Payments": "cachedStarGifts cachedUniqueStarGift getUniqueStarGift getStarGiftUpgradeAttributes",
    "Peers": """addressNameAvailability adminedPublicChannels channelAddressNameAssignmentAvailability
        validateAddressNameInteractive inactiveChannelList resolvePeerByName updatedRemotePeer updatedCommunitiesState
        communityPeerLinkRequests communityPeerLinkRequestsContext communityParticipantJoinedChats channelAdminEventLog
        channelMembers checkOwnershipTranfserAvailability peerCommands fetchChannelParticipant recentlySearchedPeers
        getFutureCreatorAfterLeave checkBotUsername getRequestedWebViewButton recentPeers generateNewChatListFilterId
        peerExportedInvitationsCreators direct_peerExportedInvitations peerExportedInvitations peerInvitationImporters
        notificationExceptionsList getPinnedItemIds joinLinkInformation joinCallLinkInformation joinCallInvitationInformation
        getChatListPeers getNextUnreadChannel getNextUnreadForumTopic sendAsAvailablePeers liveStorySendAsAvailablePeers
        notificationSoundList fetchForumChannelTopic forumChannelTopicNotificationExceptions getShareTheme localShareTheme
        shareThemeBackdrops getExportedChatFolderLinks checkChatFolderLink subscribedChatFolderUpdates requestLeaveChatFolderSuggestions
        tokenizeSearchString matchSearchTokens getChannelBoostStatus getMyBoostStatus recommendedChannels recommendedBots
        searchAdPeers isPremiumRequiredToContact getPossibleStarRefBotTargets""",
    "Resources": """collectCacheUsageStats collectStorageUsageStats renderStorageUsageStatsMessages data
        rangeData cachedRepresentation cachedRepresentationCompletePath cachedRepresentationStoragePath
        cachedRepresentationPath storageTotalSize cacheStorageTotalSize resourcePath resourceStoragePath
        shortLivedResourceCachePathPrefix completedResourcePath completedResourceStoragePath resourceRangesStatus
        status downloadThroughputEstimate applicationIcons""",
    "Stickers": """archivedStickerPacks cachedStickerPack loadedStickerPack customEmojiPack randomGreetingSticker
        searchStickers stickerSearchContext searchGifs stickerPacksAttachedToMedia validateStickerSetShortNameInteractive
        availableMessageEffects savedMessageTagData savedMessageTags emojiSearchCategories emojiSearchContext searchEmoji""",
    "Themes": "getChatThemes themes wallpapers",
}

HELD_READS = {
    "AccountData.observeAvailableColorOptions": "Held — app palette data for the name-color picker; no add-on use",
    "Calls.getCurrentGroupCall": "Held — takes a call reference with an access hash; `calls.current` covers the active call",
    "Calls.getGroupCallParticipants": "Held — takes a call reference with an access hash and an SSRC list",
    "Calls.checkGroupCall": "Held — takes a call access hash and SSRCs; call engine internals",
    "Calls.getAudioBroadcastDataSource": "Held — returns a live-stream data source; raw media transport",
    "Calls.getAudioBroadcastPart": "Held — raw live-stream audio bytes",
    "Calls.getVideoBroadcastPart": "Held — raw live-stream video bytes",
    "Calls.requestStreamState": "Held — takes a stream data source and call access hash",
    "Calls.getGroupCallPersistentSettings": "Held — local call settings entry for the call UI",
    "EngineData.subscribe": "Held — generic engine data; exposed through typed views such as `profile.peer` and `messages.watch`",
    "EngineData.get": "Held — generic engine data; exposed through typed views such as `messages.get`",
    "Feed.addedFeedContext": "Held — feed context loads pages over the network as it is used; `feed.search` covers reads",
    "Feed.forYouFeedContext": "Held — feed context loads pages over the network as it is used; `feed.search` covers reads",
    "HistoryImport.getInfo": "Held — parses an imported chat export header; part of the import flow",
    "HistoryImport.checkPeerImport": "Held — import preflight for a chat; part of the import flow",
    "Messages.unsentAndFailedMessageResources": "Held — returns media resources (local file references)",
    "Messages.pollResults": "Held — needs the poll media object and pages voters over the network; poll voters need their own typed source",
    "Messages.earliestUnseenPersonalMentionMessage": "Held — duplicate of `messages.unseenCounters.firstMentionId` and `messages.unseenMentions`",
    "Messages.earliestUnseenPersonalReactionMessage": "Held — duplicate of `messages.unseenCounters.firstReactionId` and `messages.unseenReactions`",
    "Messages.earliestUnseenPollVoteMessage": "Held — duplicate of `messages.unseenCounters.firstPollVoteId`",
    "Messages.outgoingMessageWithChatContextResult": "Held — builds an outgoing message from a bot result; write preparation",
    "Messages.getPreparedInlineMessage": "Held — bot-prepared message for a mini app share flow",
    "Messages.sparseMessageList": "Held — scrolling context object; `messages.media` pages the same tags",
    "Messages.sparseMessageCalendar": "Held — scrolling context object; `messages.forDay` and `messages.mediaCounts` cover it",
    "Messages.messageReactionList": "Held — needs an EngineMessage and read stats objects; `messages.reactors` covers it",
    "Messages.getAIComposeToneExample": "Held — reference overload; `messages.styleExample(slug)` is bound",
    "Messages.getTranscriptionModels": "Held — internal speech model catalog",
    "Messages.getAttachMenuBot": "Held — single-bot variant that may fetch over the network; `bots.attachMenu` lists the cached bots",
    "Messages.attachMenuBotsUpdates": "Held — refreshes the attach menu from the server on subscribe; `bots.attachMenu` reads the cache",
    "Messages.getBotApp": "Held — result carries the app access hash; mini app launch flow",
    "Messages.findRandomMessage": "Held — takes a tuple of ignored message ids; no add-on use",
    "Messages.getRelativeUnreadChatListIndex": "Held — returns an internal chat list index; `messages.unread` and `chats.filtered(\"unread\")` cover it",
    "Messages.pendingStoryUploadStatuses": "Held — duplicate of `stories.pendingUploads` and `stories.uploadProgress`",
    "Messages.checkStoriesUploadAvailability": "Held — story posting preflight; belongs to a future story write",
    "Messages.storyViewList": "Held — viewer list context of your own stories; needs a typed paged source and an owner check",
    "Messages.searchLocalSavedMessagesPeers": "Held — takes a name index mapping built by the app",
    "Messages.groupCallMessages": "Held — takes an end-to-end call context",
    "Notices.getServerProvidedSuggestions": "Held — app promo suggestions shown by the client",
    "Peers.updatedRemotePeer": "Held — takes a peer reference with an access hash",
    "Peers.communityPeerLinkRequests": "Held — community admin queue; needs an admin check",
    "Peers.communityPeerLinkRequestsContext": "Held — community admin queue context; needs an admin check",
    "Peers.communityParticipantJoinedChats": "Held — lists another member's chats in a community; privacy review",
    "Peers.channelAdminEventLog": "Held — admin log context; needs an admin check and a typed event projection",
    "Peers.checkOwnershipTranfserAvailability": "Held — ownership transfer preflight; part of a write flow",
    "Peers.fetchChannelParticipant": "Held — single member lookup; `chats.members(query:)` covers it",
    "Peers.getRequestedWebViewButton": "Held — bot web view flow",
    "Peers.generateNewChatListFilterId": "Held — allocates a folder id for a folder write",
    "Peers.peerExportedInvitationsCreators": "Held — invite link admins; invite links are join credentials",
    "Peers.direct_peerExportedInvitations": "Held — exported invite links are join credentials",
    "Peers.peerExportedInvitations": "Held — exported invite links are join credentials",
    "Peers.peerInvitationImporters": "Held — who joined through an invite link; admin data",
    "Peers.notificationExceptionsList": "Held — cross-chat notification settings; needs a hidden-chat filtered projection",
    "Peers.getPinnedItemIds": "Held — duplicate of `chats.pinnedIds`",
    "Peers.joinLinkInformation": "Held — resolves a private invite hash over the network; needs a typed projection and abuse limits",
    "Peers.joinCallLinkInformation": "Held — resolves a call invite hash",
    "Peers.joinCallInvitationInformation": "Held — resolves a call invitation",
    "Peers.getChatListPeers": "Held — takes a filter predicate closure; `chats.filtered` covers it",
    "Peers.getNextUnreadChannel": "Held — takes a predicate closure; `messages.unread` and `chats.filtered(\"unread\")` cover it",
    "Peers.getNextUnreadForumTopic": "Held — chat navigation helper; `messages.unread` covers unread topics",
    "Peers.fetchForumChannelTopic": "Held — network refresh of one topic; `messages.threadInfo` reads it",
    "Peers.forumChannelTopicNotificationExceptions": "Held — per-topic notification settings; low add-on value",
    "Peers.getShareTheme": "Held — share sheet theme for the client UI",
    "Peers.localShareTheme": "Held — share sheet theme for the client UI",
    "Peers.shareThemeBackdrops": "Held — share sheet backdrops for the client UI",
    "Peers.getExportedChatFolderLinks": "Held — folder invite links are join credentials",
    "Peers.checkChatFolderLink": "Held — resolves a folder invite slug over the network",
    "Peers.tokenizeSearchString": "Held — synchronous string utility with no account data",
    "Peers.matchSearchTokens": "Held — synchronous string utility with no account data",
    "Peers.getMyBoostStatus": "Held — boost slots are tied to Premium payments; payments review",
    "Peers.searchAdPeers": "Held — sponsored peer search",
    "Peers.isPremiumRequiredToContact": "Held — batch variant; `chats.requiresPremium(peerId)` is bound",
    "Peers.getPossibleStarRefBotTargets": "Held — Stars affiliate program targets; payments review",
    "Stickers.customEmojiPack": "Held — takes a TelegramMediaFile object",
    "Stickers.stickerSearchContext": "Held — search context object; `stickers.search` covers it",
    "Stickers.searchStickers": "Held — category overload takes an emoji group object; `stickers.search(query)` is bound",
    "Stickers.stickerPacksAttachedToMedia": "Held — takes a media reference with a file reference",
    "Stickers.savedMessageTagData": "Held — duplicate of `savedMessages.tags`",
    "Stickers.emojiSearchContext": "Held — search context object; `stickers.searchEmoji` covers it",
    "Stickers.searchEmoji": "Held — category overload takes an emoji group object; `stickers.searchEmoji(query)` is bound",
}

DEFAULT_CATEGORY = {
    "AccountData": "profile", "Agent": "agents", "Auth": "auth",
    "Calls": "calls", "Contacts": "contacts", "EngineData": "data",
    "Feed": "feed", "HistoryImport": "history", "ItemCache": "hostCache",
    "ItemCollections": "stickers", "Localization": "localization",
    "Messages": "messages", "Notices": "profile", "OrderedLists": "hostCache",
    "Payments": "payments", "Peers": "chats", "Preferences": "preferences",
    "Privacy": "privacy", "Resolve": "localization", "Resources": "resources",
    "SecureId": "identity", "Stickers": "stickers", "Themes": "themes",
    "UnauthorizedResources": "resources", "Wallet": "wallet",
}

SENSITIVE = {
    "AccountData": {
        "auth": "requestChangeAccountPhoneNumberVerification requestNextChangeAccountPhoneNumberVerification requestChangeAccountPhoneNumber acceptTermsOfService",
        "notifications": "registerNotificationToken unregisterNotificationToken",
    },
    "Calls": {
        "calls.credentials": "getGroupCallStreamCredentials groupCallInviteLinks",
        "calls.debug": "saveCallDebugLog saveCompleteCallDebugLog",
    },
    "Contacts": {
        "contacts.device": "deviceContactsImportedByCount findPeerByLocalContactIdentifier",
    },
    "Messages": {
        "auth": "requestMessageActionCallbackPasswordCheck requestMessageActionUrlAuth acceptMessageActionUrlAuth declineUrlAuth checkUrlAuthMatchCode",
        "secretChats": "addSecretChatMessageScreenshot",
        "payments": "sendStarsReaction cancelPendingSendStarsReaction forceSendPendingSendStarsReaction forceSendPostponedPaidMessage sendStoryStars updateStarsReactionPrivacy monoforumPerformSuggestedPostAction",
        "privacy": "editStoryPrivacy enableStoryStealthMode",
        "diagnostics": "debugResetDiscussionCaches debugResetForumHistory debugInsertLocalWidgetMessages debugAddHoles debugResetTagHoles debugReindexUnreadCounters",
    },
    "Peers": {
        "secretChats": "createSecretChat terminateSecretChat mostRecentSecretChat",
        "wallet": "getCollectibleUsernameInfo getCollectiblePhoneNumberInfo",
        "payments": "getPaidMessagesRevenue checkStarsRevenueWithdrawalAvailability requestStarsRevenueWithdrawalUrl requestStarsRevenueAdsAccountlUrl updateChannelPaidMessagesStars updateStarRefProgram connectedStarRefBots suggestedStarRefBots connectStarRefBot getStarRefBotConnection",
        "privacy": "setChatMessageAutoremoveTimeoutInteractively setChatMessageAutoremoveTimeouts updateChannelMembersHidden addNoPaidMessagesException reinstateNoPaidMessagesException setStarsReactionDefaultPrivacy",
        "contacts.tokens": "resolvePeerByPhone importContactToken exportContactToken",
        "bots.storage": "secureBotStorageUuid setBotStorageValue clearBotStorage updateBotBiometricsState botsWithBiometricState",
        "hostData": "getOpaqueChatInterfaceState setOpaqueChatInterfaceState getPerstistentChatInterfaceState setPerstistentChatInterfaceState",
    },
    "Privacy": {
        "sessions": "activeSessions webSessions cleanupSessionReviews confirmNewSessionReview terminateAnotherSession",
        "account.deletion": "updateAccountRemovalTimeout",
    },
}

RESTRICTED = {
    "Agent": "agentConfiguration",
    "Auth": "auth",
    "ItemCache": "hostCache",
    "OrderedLists": "hostCache",
    "Payments": "payments",
    "Preferences": "preferences",
    "Privacy": "privacy",
    "Resources": "resources",
    "SecureId": "identity",
    "UnauthorizedResources": "resources",
    "Wallet": "wallet",
}

MUTATING_PREFIXES = (
    "accept", "add", "allow", "apply", "begin", "buy", "cancel", "clear", "confirm", "connect", "convert",
    "copy", "create", "deactivate", "decline", "delete", "deposit", "disable", "disconnect", "dismiss", "drop",
    "edit", "enable", "enqueue", "ensure", "force", "fulfill", "hide", "import", "init", "install",
    "invalidate", "invite", "join", "keep", "launch", "leave", "like", "dislike", "managed", "mark", "move",
    "perform", "preload", "put", "rate", "refresh", "register", "reindex", "remove", "rename", "reorder",
    "replace", "report", "reset", "resume", "retry", "revert", "revoke", "save", "send", "set", "start",
    "stop", "store", "synchronized", "terminate", "toggle", "transfer", "unmark", "unregister", "unsave",
    "update", "upgrade", "upload", "withdraw",
)
MUTATING = {
    "AccountData": "refreshedAppConfiguration",
    "Messages": """fetchChannelReplyThreadMessage transcribeAudioFile transcribeAudio requestStartBot requestStartBotInGroup
        requestEditMessage requestEditLiveLocation requestUnpinAllMessages requestUpdatePinnedMessage requestCancelLiveLocation
        requestClosePoll requestMessageSelectPollOption requestUpdateTodoMessageItems getMessagesFactCheck requestForumTopics
        internalReindexSavedMessagesCustomTagsIfNeeded requestChatJoinWebView requestMessageActionCallback
        requestWebView requestSimpleWebView requestMainWebView requestAppWebView requestMiniAppButton requestBotWidgetQueryAnswer""",
    "Peers": """checkPeerChatServiceActions fetchAndUpdateCachedPeerData requestUpdateChatListFilter requestUpdateChatListFilterOrder
        requestRecommendedChannels requestGlobalRecommendedChannelsIfNeeded requestRecommendedAppsIfNeeded requestRecommendedBots
        pollChatFolderUpdates exportChatFolder exportNoPaidMessagesToken""",
    "Localization": "downloadAndApplyLocalization",
}


def classify(method, binding, writes=None, excluded=None):
    owner = method["owner"].split(".")
    section = owner[1] if len(owner) > 1 else owner[0]
    name = method["name"]
    category = DEFAULT_CATEGORY.get(section, "host")
    if binding:
        return "Read-only", binding.permission, f"`telegram.{binding.name}` ({binding.mode})"
    key = section + "." + name
    if writes and key in writes:
        bound = writes[key]
        return "Write", bound[0].permission, ", ".join(f"`{item.name}`" for item in bound) + " (confirmed)"
    if excluded and key in excluded:
        group, reason = excluded[key]
        return "Excluded", "write." + group, reason
    for permission, names in SENSITIVE.get(section, {}).items():
        if name in names.split():
            return "Sensitive", permission, "Future"
    if owner[0] == "TelegramEngineUnauthorized":
        return "Sensitive", "auth." + category, "Future"
    if name == "deleteAccount":
        return "Sensitive", "account.deletion", "Future"
    if section == "Auth" and ("Step" in name or "Password" in name):
        return "Sensitive", "auth.2fa", "Future"
    if section in RESTRICTED:
        if section == "Payments" and name in READ["Payments"].split():
            return "Read-only", "gifts.read", "Future — catalogue projection"
        return "Sensitive", RESTRICTED[section], "Future"
    if name in READ.get(section, "").split():
        held = HELD_READS.get(key)
        if held:
            return "Read-only", category + ".read", held
        return "Read-only", category + ".read", "Future — typed adapter or projection"
    if name in MUTATING.get(section, "").split() or name.startswith(MUTATING_PREFIXES):
        return "Mutating", category + ".write", "Future"
    return "Sensitive", category + ".review", "Future — effects or access review"
