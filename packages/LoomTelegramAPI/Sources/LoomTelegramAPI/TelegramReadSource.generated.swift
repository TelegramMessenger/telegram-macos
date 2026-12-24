public enum TelegramReadSource: String, CaseIterable {
    case analyticsMessageStats = "telegram.analytics.messageStats"
    case botsAttachMenu = "telegram.bots.attachMenu"
    case botsCanSendMessages = "telegram.bots.canSendMessages"
    case botsCommands = "telegram.bots.commands"
    case botsRecentApps = "telegram.bots.recentApps"
    case botsRecentInline = "telegram.bots.recentInline"
    case botsRecommended = "telegram.bots.recommended"
    case botsRecommendedAppIds = "telegram.bots.recommendedAppIds"
    case botsUsernameAvailability = "telegram.bots.usernameAvailability"
    case callsCachedDisplayPeers = "telegram.calls.cachedDisplayPeers"
    case callsCurrent = "telegram.calls.current"
    case callsHistory = "telegram.calls.history"
    case callsServerTime = "telegram.calls.serverTime"
    case chatsAdministeredPublicChannels = "telegram.chats.administeredPublicChannels"
    case chatsBoostStatus = "telegram.chats.boostStatus"
    case chatsBoostsAndPremium = "telegram.chats.boostsAndPremium"
    case chatsCanCreatePublicChannel = "telegram.chats.canCreatePublicChannel"
    case chatsCommunities = "telegram.chats.communities"
    case chatsCommunitiesState = "telegram.chats.communitiesState"
    case chatsDiscussionGroups = "telegram.chats.discussionGroups"
    case chatsFiltered = "telegram.chats.filtered"
    case chatsFolderChats = "telegram.chats.folderChats"
    case chatsFolderStatus = "telegram.chats.folderStatus"
    case chatsFolderUpdates = "telegram.chats.folderUpdates"
    case chatsFolders = "telegram.chats.folders"
    case chatsFoldersSynced = "telegram.chats.foldersSynced"
    case chatsInactiveChannels = "telegram.chats.inactiveChannels"
    case chatsIsInCollapsedCommunity = "telegram.chats.isInCollapsedCommunity"
    case chatsLastMessages = "telegram.chats.lastMessages"
    case chatsLeaveFolderSuggestions = "telegram.chats.leaveFolderSuggestions"
    case chatsList = "telegram.chats.list"
    case chatsLocalChannelIds = "telegram.chats.localChannelIds"
    case chatsMembers = "telegram.chats.members"
    case chatsNextOwner = "telegram.chats.nextOwner"
    case chatsOnlineCount = "telegram.chats.onlineCount"
    case chatsPeerUnread = "telegram.chats.peerUnread"
    case chatsPeers = "telegram.chats.peers"
    case chatsPinnedIds = "telegram.chats.pinnedIds"
    case chatsPinnedTopics = "telegram.chats.pinnedTopics"
    case chatsRecentPeers = "telegram.chats.recentPeers"
    case chatsRecentSearches = "telegram.chats.recentSearches"
    case chatsRecommendedChannelIds = "telegram.chats.recommendedChannelIds"
    case chatsRecommendedChannels = "telegram.chats.recommendedChannels"
    case chatsRequiresPremium = "telegram.chats.requiresPremium"
    case chatsSearchForumTopics = "telegram.chats.searchForumTopics"
    case chatsSearchLocalPeers = "telegram.chats.searchLocalPeers"
    case chatsSearchMembers = "telegram.chats.searchMembers"
    case chatsSendAsPeers = "telegram.chats.sendAsPeers"
    case chatsSuggestions = "telegram.chats.suggestions"
    case chatsThreads = "telegram.chats.threads"
    case chatsUnreadPeerIds = "telegram.chats.unreadPeerIds"
    case chatsUnreadSummary = "telegram.chats.unreadSummary"
    case chatsUsernameAssignment = "telegram.chats.usernameAssignment"
    case chatsWatchFolders = "telegram.chats.watchFolders"
    case contactsCloseFriends = "telegram.contacts.closeFriends"
    case contactsList = "telegram.contacts.list"
    case contactsPage = "telegram.contacts.page"
    case contactsSearch = "telegram.contacts.search"
    case contactsTopIds = "telegram.contacts.topIds"
    case contactsWithPresence = "telegram.contacts.withPresence"
    case eventsOnCall = "telegram.events.onCall"
    case eventsOnChatListChange = "telegram.events.onChatListChange"
    case eventsOnDelete = "telegram.events.onDelete"
    case eventsOnEdit = "telegram.events.onEdit"
    case eventsOnNewMessage = "telegram.events.onNewMessage"
    case eventsOnReaction = "telegram.events.onReaction"
    case eventsOnReadState = "telegram.events.onReadState"
    case eventsOnStoryPosted = "telegram.events.onStoryPosted"
    case eventsOnTyping = "telegram.events.onTyping"
    case feedInterests = "telegram.feed.interests"
    case feedSearch = "telegram.feed.search"
    case giftsCachedCollectible = "telegram.gifts.cachedCollectible"
    case giftsCatalog = "telegram.gifts.catalog"
    case giftsCollectible = "telegram.gifts.collectible"
    case giftsPeer = "telegram.gifts.peer"
    case giftsPeerCount = "telegram.gifts.peerCount"
    case giftsUpgradeAttributes = "telegram.gifts.upgradeAttributes"
    case localizationCountries = "telegram.localization.countries"
    case localizationDeepLinkInfo = "telegram.localization.deepLinkInfo"
    case localizationPreview = "telegram.localization.preview"
    case localizationSuggestion = "telegram.localization.suggestion"
    case messagesActiveLiveLocations = "telegram.messages.activeLiveLocations"
    case messagesAround = "telegram.messages.around"
    case messagesAuthor = "telegram.messages.author"
    case messagesByLink = "telegram.messages.byLink"
    case messagesContext = "telegram.messages.context"
    case messagesDownload = "telegram.messages.download"
    case messagesFailedGroup = "telegram.messages.failedGroup"
    case messagesFindAtTime = "telegram.messages.findAtTime"
    case messagesForDay = "telegram.messages.forDay"
    case messagesGet = "telegram.messages.get"
    case messagesGroup = "telegram.messages.group"
    case messagesHasSavedPeers = "telegram.messages.hasSavedPeers"
    case messagesHistory = "telegram.messages.history"
    case messagesInRange = "telegram.messages.inRange"
    case messagesLink = "telegram.messages.link"
    case messagesLinkPreviews = "telegram.messages.linkPreviews"
    case messagesLoad = "telegram.messages.load"
    case messagesLocallyDeleted = "telegram.messages.locallyDeleted"
    case messagesLookupCorrelationId = "telegram.messages.lookupCorrelationId"
    case messagesMedia = "telegram.messages.media"
    case messagesMediaCounts = "telegram.messages.mediaCounts"
    case messagesPeerLiveLocations = "telegram.messages.peerLiveLocations"
    case messagesPinned = "telegram.messages.pinned"
    case messagesQuickReplies = "telegram.messages.quickReplies"
    case messagesReactors = "telegram.messages.reactors"
    case messagesReadReceipts = "telegram.messages.readReceipts"
    case messagesReadStats = "telegram.messages.readStats"
    case messagesRecent = "telegram.messages.recent"
    case messagesRecentHashtags = "telegram.messages.recentHashtags"
    case messagesRemotelyDeleted = "telegram.messages.remotelyDeleted"
    case messagesResolveLink = "telegram.messages.resolveLink"
    case messagesSavedPeerHead = "telegram.messages.savedPeerHead"
    case messagesSavedPeersCount = "telegram.messages.savedPeersCount"
    case messagesSearch = "telegram.messages.search"
    case messagesSearchCount = "telegram.messages.searchCount"
    case messagesSearchHashtag = "telegram.messages.searchHashtag"
    case messagesStyleExample = "telegram.messages.styleExample"
    case messagesSummarize = "telegram.messages.summarize"
    case messagesSummary = "telegram.messages.summary"
    case messagesThread = "telegram.messages.thread"
    case messagesThreadInfo = "telegram.messages.threadInfo"
    case messagesThreadTree = "telegram.messages.threadTree"
    case messagesTop = "telegram.messages.top"
    case messagesTranscriptionLanguages = "telegram.messages.transcriptionLanguages"
    case messagesTranslate = "telegram.messages.translate"
    case messagesTranslationAvailability = "telegram.messages.translationAvailability"
    case messagesUnread = "telegram.messages.unread"
    case messagesUnseenCounters = "telegram.messages.unseenCounters"
    case messagesUnseenMentions = "telegram.messages.unseenMentions"
    case messagesUnseenReactions = "telegram.messages.unseenReactions"
    case messagesUnseenReplies = "telegram.messages.unseenReplies"
    case messagesWatch = "telegram.messages.watch"
    case messagesWindow = "telegram.messages.window"
    case profileCollectibleUsername = "telegram.profile.collectibleUsername"
    case profileCommonChats = "telegram.profile.commonChats"
    case profileDismissedSuggestions = "telegram.profile.dismissedSuggestions"
    case profileFindChannel = "telegram.profile.findChannel"
    case profileInfo = "telegram.profile.info"
    case profileNotificationSounds = "telegram.profile.notificationSounds"
    case profilePeer = "telegram.profile.peer"
    case profilePhotos = "telegram.profile.photos"
    case profilePresence = "telegram.profile.presence"
    case profileResolveUsername = "telegram.profile.resolveUsername"
    case profileSavedMusicIds = "telegram.profile.savedMusicIds"
    case profileSearchRemotePeers = "telegram.profile.searchRemotePeers"
    case profileSelf = "telegram.profile.self"
    case profileSimilarity = "telegram.profile.similarity"
    case profileSupportId = "telegram.profile.supportId"
    case profileTimeZones = "telegram.profile.timeZones"
    case profileUsernameAvailability = "telegram.profile.usernameAvailability"
    case profileUsernames = "telegram.profile.usernames"
    case profileValidateUsername = "telegram.profile.validateUsername"
    case reactionsAvailable = "telegram.reactions.available"
    case reactionsMessageEffects = "telegram.reactions.messageEffects"
    case reactionsSendAsChannels = "telegram.reactions.sendAsChannels"
    case savedMessagesMessages = "telegram.savedMessages.messages"
    case savedMessagesTagCounts = "telegram.savedMessages.tagCounts"
    case savedMessagesTags = "telegram.savedMessages.tags"
    case searchChats = "telegram.search.chats"
    case searchCount = "telegram.search.count"
    case searchGifs = "telegram.search.gifs"
    case searchHashtag = "telegram.search.hashtag"
    case searchMessages = "telegram.search.messages"
    case searchRanked = "telegram.search.ranked"
    case starsBalance = "telegram.stars.balance"
    case starsTransactions = "telegram.stars.transactions"
    case statsCanView = "telegram.stats.canView"
    case statsChannel = "telegram.stats.channel"
    case statsGroup = "telegram.stats.group"
    case statsMessage = "telegram.stats.message"
    case stickersArchivedPacks = "telegram.stickers.archivedPacks"
    case stickersCachedPack = "telegram.stickers.cachedPack"
    case stickersEmojiCategories = "telegram.stickers.emojiCategories"
    case stickersFeaturedPacks = "telegram.stickers.featuredPacks"
    case stickersGreeting = "telegram.stickers.greeting"
    case stickersInlineFiles = "telegram.stickers.inlineFiles"
    case stickersInstalledItems = "telegram.stickers.installedItems"
    case stickersIsGifSaved = "telegram.stickers.isGifSaved"
    case stickersIsSaved = "telegram.stickers.isSaved"
    case stickersLoadPack = "telegram.stickers.loadPack"
    case stickersLocalInlineFiles = "telegram.stickers.localInlineFiles"
    case stickersMyPacks = "telegram.stickers.myPacks"
    case stickersPacks = "telegram.stickers.packs"
    case stickersPeerEmojiPack = "telegram.stickers.peerEmojiPack"
    case stickersPeerPack = "telegram.stickers.peerPack"
    case stickersRecent = "telegram.stickers.recent"
    case stickersSaved = "telegram.stickers.saved"
    case stickersSavedGifs = "telegram.stickers.savedGifs"
    case stickersSearch = "telegram.stickers.search"
    case stickersSearchEmoji = "telegram.stickers.searchEmoji"
    case stickersSearchEmojiKeywords = "telegram.stickers.searchEmojiKeywords"
    case stickersSearchEmojiPacks = "telegram.stickers.searchEmojiPacks"
    case stickersSearchPacks = "telegram.stickers.searchPacks"
    case stickersSearchRemoteEmojiPacks = "telegram.stickers.searchRemoteEmojiPacks"
    case stickersSearchRemotePacks = "telegram.stickers.searchRemotePacks"
    case stickersSuggestPackName = "telegram.stickers.suggestPackName"
    case stickersValidatePackName = "telegram.stickers.validatePackName"
    case storiesAllUploadProgress = "telegram.stories.allUploadProgress"
    case storiesGet = "telegram.stories.get"
    case storiesLink = "telegram.stories.link"
    case storiesPeerActive = "telegram.stories.peerActive"
    case storiesPeerArchive = "telegram.stories.peerArchive"
    case storiesPeerPinned = "telegram.stories.peerPinned"
    case storiesPeerReady = "telegram.stories.peerReady"
    case storiesPeerStats = "telegram.stories.peerStats"
    case storiesPendingId = "telegram.stories.pendingId"
    case storiesPendingUploads = "telegram.stories.pendingUploads"
    case storiesSendAsChannels = "telegram.stories.sendAsChannels"
    case storiesSendAsPeers = "telegram.stories.sendAsPeers"
    case storiesSubscriptions = "telegram.stories.subscriptions"
    case storiesUploadEvents = "telegram.stories.uploadEvents"
    case storiesUploadProgress = "telegram.stories.uploadProgress"
    case themesChatThemes = "telegram.themes.chatThemes"
    case themesList = "telegram.themes.list"
    case themesWallpapers = "telegram.themes.wallpapers"

    public var permission: TelegramReadPermission {
        switch self {
        case .analyticsMessageStats, .chatsLastMessages, .eventsOnDelete, .eventsOnEdit, .eventsOnNewMessage, .eventsOnReaction, .messagesActiveLiveLocations, .messagesAround, .messagesAuthor, .messagesByLink, .messagesContext, .messagesDownload, .messagesFailedGroup, .messagesFindAtTime, .messagesForDay, .messagesGet, .messagesGroup, .messagesHasSavedPeers, .messagesHistory, .messagesInRange, .messagesLink, .messagesLinkPreviews, .messagesLoad, .messagesLocallyDeleted, .messagesLookupCorrelationId, .messagesMedia, .messagesMediaCounts, .messagesPeerLiveLocations, .messagesPinned, .messagesQuickReplies, .messagesReactors, .messagesReadReceipts, .messagesReadStats, .messagesRecent, .messagesRecentHashtags, .messagesRemotelyDeleted, .messagesResolveLink, .messagesSavedPeerHead, .messagesSavedPeersCount, .messagesSearch, .messagesSearchCount, .messagesSearchHashtag, .messagesStyleExample, .messagesSummarize, .messagesSummary, .messagesThread, .messagesThreadInfo, .messagesThreadTree, .messagesTop, .messagesTranscriptionLanguages, .messagesTranslate, .messagesTranslationAvailability, .messagesUnread, .messagesUnseenCounters, .messagesUnseenMentions, .messagesUnseenReactions, .messagesUnseenReplies, .messagesWatch, .messagesWindow, .savedMessagesMessages, .savedMessagesTagCounts, .savedMessagesTags, .searchCount, .searchHashtag, .searchMessages, .searchRanked: return .init(rawValue: "messages.read")
        case .botsAttachMenu, .botsCanSendMessages, .botsCommands, .botsRecentApps, .botsRecentInline, .botsRecommended, .botsRecommendedAppIds, .botsUsernameAvailability: return .init(rawValue: "bots.read")
        case .callsCachedDisplayPeers, .callsCurrent, .callsHistory, .callsServerTime, .eventsOnCall: return .init(rawValue: "calls.read")
        case .chatsAdministeredPublicChannels, .chatsBoostStatus, .chatsBoostsAndPremium, .chatsCanCreatePublicChannel, .chatsCommunities, .chatsCommunitiesState, .chatsDiscussionGroups, .chatsFiltered, .chatsFolderChats, .chatsFolderStatus, .chatsFolderUpdates, .chatsFolders, .chatsFoldersSynced, .chatsInactiveChannels, .chatsIsInCollapsedCommunity, .chatsLeaveFolderSuggestions, .chatsList, .chatsLocalChannelIds, .chatsMembers, .chatsNextOwner, .chatsOnlineCount, .chatsPeerUnread, .chatsPeers, .chatsPinnedIds, .chatsPinnedTopics, .chatsRecentPeers, .chatsRecentSearches, .chatsRecommendedChannelIds, .chatsRecommendedChannels, .chatsRequiresPremium, .chatsSearchForumTopics, .chatsSearchLocalPeers, .chatsSearchMembers, .chatsSendAsPeers, .chatsSuggestions, .chatsThreads, .chatsUnreadPeerIds, .chatsUnreadSummary, .chatsUsernameAssignment, .chatsWatchFolders, .eventsOnChatListChange, .eventsOnReadState, .eventsOnTyping, .searchChats: return .init(rawValue: "chats.read")
        case .contactsCloseFriends, .contactsList, .contactsPage, .contactsSearch, .contactsTopIds, .contactsWithPresence: return .init(rawValue: "contacts.read")
        case .eventsOnStoryPosted, .storiesAllUploadProgress, .storiesGet, .storiesLink, .storiesPeerActive, .storiesPeerArchive, .storiesPeerPinned, .storiesPeerReady, .storiesPeerStats, .storiesPendingId, .storiesPendingUploads, .storiesSendAsChannels, .storiesSendAsPeers, .storiesSubscriptions, .storiesUploadEvents, .storiesUploadProgress: return .init(rawValue: "stories.read")
        case .feedInterests, .feedSearch: return .init(rawValue: "feed.read")
        case .giftsCachedCollectible, .giftsCatalog, .giftsCollectible, .giftsPeer, .giftsPeerCount, .giftsUpgradeAttributes: return .init(rawValue: "gifts.read")
        case .localizationCountries, .localizationDeepLinkInfo, .localizationPreview, .localizationSuggestion: return .init(rawValue: "localization.read")
        case .profileCollectibleUsername, .profileCommonChats, .profileDismissedSuggestions, .profileFindChannel, .profileInfo, .profileNotificationSounds, .profilePeer, .profilePhotos, .profilePresence, .profileResolveUsername, .profileSavedMusicIds, .profileSearchRemotePeers, .profileSelf, .profileSimilarity, .profileSupportId, .profileTimeZones, .profileUsernameAvailability, .profileUsernames, .profileValidateUsername: return .init(rawValue: "profile.read")
        case .reactionsAvailable, .reactionsMessageEffects, .reactionsSendAsChannels: return .init(rawValue: "reactions.read")
        case .searchGifs, .stickersArchivedPacks, .stickersCachedPack, .stickersEmojiCategories, .stickersFeaturedPacks, .stickersGreeting, .stickersInlineFiles, .stickersInstalledItems, .stickersIsGifSaved, .stickersIsSaved, .stickersLoadPack, .stickersLocalInlineFiles, .stickersMyPacks, .stickersPacks, .stickersPeerEmojiPack, .stickersPeerPack, .stickersRecent, .stickersSaved, .stickersSavedGifs, .stickersSearch, .stickersSearchEmoji, .stickersSearchEmojiKeywords, .stickersSearchEmojiPacks, .stickersSearchPacks, .stickersSearchRemoteEmojiPacks, .stickersSearchRemotePacks, .stickersSuggestPackName, .stickersValidatePackName: return .init(rawValue: "stickers.read")
        case .starsBalance, .starsTransactions: return .init(rawValue: "stars.read")
        case .statsCanView, .statsChannel, .statsGroup, .statsMessage: return .init(rawValue: "stats.read")
        case .themesChatThemes, .themesList, .themesWallpapers: return .init(rawValue: "themes.read")
        }
    }

    public var delivery: TelegramReadDelivery {
        switch self {
        case .analyticsMessageStats, .botsAttachMenu, .botsCanSendMessages, .botsUsernameAvailability, .callsCachedDisplayPeers, .callsServerTime, .chatsAdministeredPublicChannels, .chatsBoostStatus, .chatsCanCreatePublicChannel, .chatsDiscussionGroups, .chatsInactiveChannels, .chatsLeaveFolderSuggestions, .chatsMembers, .chatsNextOwner, .chatsOnlineCount, .chatsSearchForumTopics, .chatsSearchLocalPeers, .chatsSendAsPeers, .chatsUsernameAssignment, .contactsSearch, .feedInterests, .feedSearch, .giftsCachedCollectible, .giftsCollectible, .giftsUpgradeAttributes, .localizationCountries, .localizationDeepLinkInfo, .localizationPreview, .localizationSuggestion, .messagesAuthor, .messagesByLink, .messagesDownload, .messagesFailedGroup, .messagesFindAtTime, .messagesGet, .messagesLink, .messagesReactors, .messagesReadReceipts, .messagesReadStats, .messagesResolveLink, .messagesSearch, .messagesSearchCount, .messagesSearchHashtag, .messagesStyleExample, .messagesSummarize, .messagesTranscriptionLanguages, .messagesTranslate, .profileCollectibleUsername, .profileFindChannel, .profilePhotos, .profileSearchRemotePeers, .profileSimilarity, .profileSupportId, .profileUsernameAvailability, .reactionsSendAsChannels, .searchChats, .searchCount, .searchGifs, .searchHashtag, .searchMessages, .searchRanked, .starsTransactions, .stickersArchivedPacks, .stickersGreeting, .stickersInlineFiles, .stickersLocalInlineFiles, .stickersMyPacks, .stickersSearchEmojiKeywords, .stickersSearchRemoteEmojiPacks, .stickersSearchRemotePacks, .stickersSuggestPackName, .storiesGet, .storiesLink, .storiesSendAsChannels, .storiesSendAsPeers: return .once
        case .botsCommands, .botsRecentApps, .botsRecentInline, .botsRecommended, .botsRecommendedAppIds, .callsCurrent, .callsHistory, .chatsBoostsAndPremium, .chatsCommunities, .chatsCommunitiesState, .chatsFiltered, .chatsFolderChats, .chatsFolderStatus, .chatsFolderUpdates, .chatsFolders, .chatsFoldersSynced, .chatsIsInCollapsedCommunity, .chatsLastMessages, .chatsList, .chatsLocalChannelIds, .chatsPeerUnread, .chatsPeers, .chatsPinnedIds, .chatsPinnedTopics, .chatsRecentPeers, .chatsRecentSearches, .chatsRecommendedChannelIds, .chatsRecommendedChannels, .chatsRequiresPremium, .chatsSuggestions, .chatsThreads, .chatsUnreadPeerIds, .chatsUnreadSummary, .chatsWatchFolders, .contactsCloseFriends, .contactsList, .contactsPage, .contactsTopIds, .contactsWithPresence, .eventsOnCall, .eventsOnChatListChange, .eventsOnDelete, .eventsOnEdit, .eventsOnNewMessage, .eventsOnReaction, .eventsOnReadState, .eventsOnStoryPosted, .eventsOnTyping, .giftsCatalog, .giftsPeer, .giftsPeerCount, .messagesActiveLiveLocations, .messagesAround, .messagesContext, .messagesForDay, .messagesGroup, .messagesHasSavedPeers, .messagesHistory, .messagesInRange, .messagesLinkPreviews, .messagesMedia, .messagesMediaCounts, .messagesPeerLiveLocations, .messagesPinned, .messagesQuickReplies, .messagesRecent, .messagesRecentHashtags, .messagesSavedPeerHead, .messagesSavedPeersCount, .messagesSummary, .messagesThread, .messagesThreadInfo, .messagesThreadTree, .messagesTop, .messagesTranslationAvailability, .messagesUnread, .messagesUnseenCounters, .messagesUnseenMentions, .messagesUnseenReactions, .messagesUnseenReplies, .messagesWatch, .messagesWindow, .profileCommonChats, .profileDismissedSuggestions, .profileInfo, .profileNotificationSounds, .profilePeer, .profilePresence, .profileSavedMusicIds, .profileSelf, .profileTimeZones, .profileUsernames, .reactionsAvailable, .reactionsMessageEffects, .savedMessagesMessages, .savedMessagesTagCounts, .savedMessagesTags, .starsBalance, .statsCanView, .statsChannel, .statsGroup, .statsMessage, .stickersEmojiCategories, .stickersFeaturedPacks, .stickersInstalledItems, .stickersIsGifSaved, .stickersIsSaved, .stickersPacks, .stickersPeerEmojiPack, .stickersPeerPack, .stickersRecent, .stickersSaved, .stickersSavedGifs, .stickersSearchEmojiPacks, .stickersSearchPacks, .storiesAllUploadProgress, .storiesPeerActive, .storiesPeerArchive, .storiesPeerPinned, .storiesPeerReady, .storiesPeerStats, .storiesPendingUploads, .storiesSubscriptions, .storiesUploadEvents, .storiesUploadProgress: return .live
        case .chatsSearchMembers, .messagesLoad, .profileResolveUsername, .profileValidateUsername, .stickersCachedPack, .stickersLoadPack, .stickersSearch, .stickersSearchEmoji, .stickersValidatePackName, .themesChatThemes, .themesList, .themesWallpapers: return .progressive
        case .messagesLocallyDeleted, .messagesLookupCorrelationId, .messagesRemotelyDeleted, .storiesPendingId: return .sync
        }
    }

    public var parameters: [TelegramReadParameter] {
        switch self {
        case .analyticsMessageStats: return [.init("peerId", .peerId), .init("from", .int32, omittable: true, nullable: true), .init("to", .int32, omittable: true, nullable: true), .init("maxMessages", .analyticsMaxMessages, omittable: true), .init("topWordsLimit", .topWordsLimit, omittable: true)]
        case .botsAttachMenu, .botsRecentApps, .botsRecentInline, .botsRecommendedAppIds, .callsServerTime, .chatsAdministeredPublicChannels, .chatsCommunities, .chatsCommunitiesState, .chatsDiscussionGroups, .chatsFolderStatus, .chatsFolders, .chatsFoldersSynced, .chatsInactiveChannels, .chatsRecentPeers, .chatsRecentSearches, .chatsUnreadSummary, .chatsWatchFolders, .contactsCloseFriends, .contactsList, .contactsTopIds, .contactsWithPresence, .feedInterests, .giftsCatalog, .messagesActiveLiveLocations, .messagesHasSavedPeers, .messagesRecentHashtags, .messagesSavedPeerHead, .messagesSavedPeersCount, .profileDismissedSuggestions, .profileNotificationSounds, .profileSavedMusicIds, .profileSelf, .profileSupportId, .profileTimeZones, .reactionsAvailable, .reactionsMessageEffects, .savedMessagesTagCounts, .savedMessagesTags, .starsBalance, .stickersFeaturedPacks, .stickersGreeting, .stickersMyPacks, .stickersRecent, .stickersSaved, .stickersSavedGifs, .storiesAllUploadProgress, .storiesPendingUploads, .storiesSendAsChannels, .storiesUploadEvents: return []
        case .botsCanSendMessages: return [.init("botId", .peerId)]
        case .botsCommands, .chatsPinnedTopics, .chatsRequiresPremium, .profilePeer: return [.init("id", .peerId)]
        case .botsRecommended, .callsCachedDisplayPeers, .callsCurrent, .chatsBoostStatus, .chatsBoostsAndPremium, .chatsIsInCollapsedCommunity, .chatsNextOwner, .chatsOnlineCount, .chatsPeerUnread, .chatsSendAsPeers, .chatsSuggestions, .giftsPeerCount, .messagesMediaCounts, .messagesPeerLiveLocations, .messagesTop, .messagesUnseenCounters, .profileInfo, .profilePhotos, .profilePresence, .profileUsernames, .statsCanView, .statsChannel, .statsGroup, .stickersPeerEmojiPack, .stickersPeerPack, .storiesPeerActive, .storiesPeerArchive, .storiesPeerPinned, .storiesPeerStats, .storiesSendAsPeers: return [.init("peerId", .peerId)]
        case .botsUsernameAvailability, .profileCollectibleUsername: return [.init("username", .string)]
        case .callsHistory: return [.init("scope", .callScope, omittable: true), .init("count", .count, omittable: true), .init("cursor", .messageCursor, omittable: true, nullable: true)]
        case .chatsCanCreatePublicChannel: return [.init("location", .bool, omittable: true)]
        case .chatsFiltered: return [.init("filter", .chatFilter, omittable: true), .init("folderId", .int32, omittable: true, nullable: true), .init("count", .count, omittable: true), .init("cursor", .chatCursor, omittable: true, nullable: true)]
        case .chatsFolderChats: return [.init("folderId", .int32), .init("count", .count, omittable: true), .init("cursor", .chatCursor, omittable: true, nullable: true)]
        case .chatsFolderUpdates, .chatsLeaveFolderSuggestions: return [.init("folderId", .int32)]
        case .chatsLastMessages, .profileCommonChats, .profileSimilarity: return [.init("peerId", .peerId), .init("count", .count, omittable: true)]
        case .chatsList: return [.init("folder", .chatFolder, omittable: true), .init("count", .count, omittable: true), .init("cursor", .chatCursor, omittable: true, nullable: true)]
        case .chatsLocalChannelIds: return [.init("count", .count)]
        case .chatsMembers: return [.init("peerId", .peerId), .init("filter", .memberFilter, omittable: true), .init("query", .string, omittable: true, nullable: true), .init("offset", .offset, omittable: true), .init("count", .count, omittable: true), .init("cursor", .cursor, omittable: true, nullable: true)]
        case .chatsPeers: return [.init("folder", .chatFolder, omittable: true), .init("count", .count, omittable: true)]
        case .chatsPinnedIds, .chatsUnreadPeerIds: return [.init("folder", .chatFolder, omittable: true)]
        case .chatsRecommendedChannelIds: return [.init("peerId", .peerId, nullable: true)]
        case .chatsRecommendedChannels, .chatsUsernameAssignment, .eventsOnDelete, .eventsOnEdit, .eventsOnReadState, .eventsOnStoryPosted, .eventsOnTyping, .messagesTranscriptionLanguages, .messagesTranslationAvailability: return [.init("peerId", .peerId, omittable: true, nullable: true)]
        case .chatsSearchForumTopics: return [.init("peerId", .peerId), .init("query", .string, nullable: true), .init("iconEmojiId", .int64, omittable: true, nullable: true)]
        case .chatsSearchLocalPeers, .contactsSearch, .profileSearchRemotePeers, .stickersSearchEmojiPacks, .stickersSearchPacks, .stickersSearchRemoteEmojiPacks, .stickersSearchRemotePacks: return [.init("query", .string)]
        case .chatsSearchMembers: return [.init("peerId", .peerId), .init("query", .string)]
        case .chatsThreads: return [.init("peerId", .peerId), .init("isMonoforum", .bool, omittable: true)]
        case .contactsPage: return [.init("count", .count, omittable: true), .init("cursor", .cursor, omittable: true, nullable: true), .init("withPresence", .bool, omittable: true)]
        case .eventsOnCall: return [.init("scope", .callEventScope, omittable: true)]
        case .eventsOnChatListChange: return [.init("folder", .chatFolder, omittable: true, nullable: true)]
        case .eventsOnNewMessage: return [.init("filter", .eventFilter, omittable: true), .init("peerId", .peerId, omittable: true, nullable: true), .init("incomingOnly", .bool, omittable: true), .init("hasMedia", .bool, omittable: true, nullable: true), .init("query", .string, omittable: true, nullable: true), .init("minLength", .integer, omittable: true, nullable: true)]
        case .eventsOnReaction: return [.init("peerId", .peerId, omittable: true, nullable: true), .init("messageId", .messageId, omittable: true, nullable: true)]
        case .feedSearch: return [.init("query", .string), .init("limit", .count)]
        case .giftsCachedCollectible, .giftsCollectible, .messagesResolveLink: return [.init("slug", .string)]
        case .giftsPeer: return [.init("peerId", .peerId), .init("filter", .giftFilter, omittable: true), .init("sort", .giftSort, omittable: true), .init("count", .count, omittable: true)]
        case .giftsUpgradeAttributes: return [.init("giftId", .int64)]
        case .localizationCountries: return [.init("langCode", .string, omittable: true, nullable: true), .init("forceUpdate", .bool, omittable: true)]
        case .localizationDeepLinkInfo: return [.init("path", .string)]
        case .localizationPreview: return [.init("identifier", .string)]
        case .localizationSuggestion: return [.init("languageCode", .string), .init("extractKeys", .strings)]
        case .messagesAround: return [.init("peerId", .peerId), .init("messageId", .messageId), .init("count", .count, omittable: true)]
        case .messagesAuthor, .messagesFailedGroup, .messagesGet, .messagesReadStats, .messagesWatch: return [.init("id", .messageId)]
        case .messagesByLink: return [.init("link", .messageLink)]
        case .messagesContext: return [.init("peerId", .peerId), .init("messageId", .messageId), .init("before", .contextWindow, omittable: true), .init("after", .contextWindow, omittable: true)]
        case .messagesDownload, .messagesGroup, .messagesReadReceipts, .messagesSummary, .statsMessage: return [.init("messageId", .messageId)]
        case .messagesFindAtTime: return [.init("peerId", .peerId), .init("threadId", .int64, nullable: true), .init("timestamp", .int32)]
        case .messagesForDay: return [.init("peerId", .peerId), .init("date", .dayDate), .init("tzOffset", .tzOffset, omittable: true), .init("count", .count, omittable: true), .init("cursor", .messageCursor, omittable: true, nullable: true)]
        case .messagesHistory, .messagesPinned, .messagesUnseenMentions, .messagesUnseenReactions, .messagesUnseenReplies: return [.init("peerId", .peerId), .init("count", .count, omittable: true), .init("cursor", .messageCursor, omittable: true, nullable: true)]
        case .messagesInRange: return [.init("peerId", .peerId), .init("from", .int32), .init("to", .int32), .init("count", .count, omittable: true), .init("cursor", .messageCursor, omittable: true, nullable: true)]
        case .messagesLink: return [.init("peerId", .peerId), .init("messageId", .messageId), .init("isThread", .bool, omittable: true)]
        case .messagesLinkPreviews: return [.init("peerId", .peerId), .init("messageId", .messageId, omittable: true, nullable: true), .init("count", .count, omittable: true), .init("cursor", .messageCursor, omittable: true, nullable: true)]
        case .messagesLoad: return [.init("messageIds", .nonemptyMessageIds)]
        case .messagesLocallyDeleted, .messagesRemotelyDeleted: return [.init("ids", .messageIds)]
        case .messagesLookupCorrelationId: return [.init("correlationId", .int64)]
        case .messagesMedia: return [.init("peerId", .peerId), .init("filter", .mediaFilter, omittable: true), .init("count", .count, omittable: true), .init("cursor", .messageCursor, omittable: true, nullable: true)]
        case .messagesQuickReplies: return [.init("onlyRemote", .bool, omittable: true)]
        case .messagesReactors: return [.init("messageId", .messageId), .init("reaction", .reactionKey, omittable: true, nullable: true), .init("count", .count, omittable: true), .init("cursor", .cursor, omittable: true, nullable: true)]
        case .messagesRecent: return [.init("count", .count, omittable: true)]
        case .messagesSearch: return [.init("peerId", .peerId, nullable: true), .init("query", .string), .init("limit", .count, omittable: true)]
        case .messagesSearchCount: return [.init("peerId", .peerId, nullable: true), .init("query", .string)]
        case .messagesSearchHashtag: return [.init("hashtag", .string), .init("limit", .count, omittable: true)]
        case .messagesStyleExample: return [.init("slug", .string), .init("num", .int32)]
        case .messagesSummarize: return [.init("messageId", .messageId), .init("toLang", .string, omittable: true, nullable: true)]
        case .messagesThread: return [.init("peerId", .peerId), .init("threadId", .int64), .init("count", .count, omittable: true), .init("cursor", .messageCursor, omittable: true, nullable: true)]
        case .messagesThreadInfo: return [.init("peerId", .peerId), .init("threadId", .int64)]
        case .messagesThreadTree: return [.init("peerId", .peerId), .init("rootMessageId", .messageId), .init("maxDepth", .threadDepth, omittable: true), .init("maxNodes", .count, omittable: true)]
        case .messagesTranslate: return [.init("messageId", .messageId), .init("toLang", .string), .init("tone", .translationTone, omittable: true)]
        case .messagesUnread: return [.init("count", .count, omittable: true), .init("cursor", .messageCursor, omittable: true, nullable: true), .init("folder", .chatFolder, omittable: true, nullable: true), .init("folderId", .int32, omittable: true, nullable: true), .init("includeMuted", .bool, omittable: true)]
        case .messagesWindow: return [.init("peerId", .peerId), .init("anchorId", .messageId, omittable: true, nullable: true), .init("count", .count, omittable: true), .init("cursor", .messageCursor, omittable: true, nullable: true), .init("direction", .windowDirection, omittable: true)]
        case .profileFindChannel: return [.init("channelId", .int64)]
        case .profileResolveUsername: return [.init("name", .string), .init("ageLimit", .int32, omittable: true)]
        case .profileUsernameAvailability, .profileValidateUsername: return [.init("name", .string)]
        case .reactionsSendAsChannels: return [.init("useLocalCache", .bool)]
        case .savedMessagesMessages: return [.init("tag", .reactionKey, omittable: true, nullable: true), .init("count", .count, omittable: true), .init("cursor", .messageCursor, omittable: true, nullable: true)]
        case .searchChats: return [.init("query", .string), .init("scope", .searchScope, omittable: true)]
        case .searchCount: return [.init("query", .string), .init("filter", .searchFilter, omittable: true), .init("peerId", .peerId, omittable: true, nullable: true), .init("fromPeerId", .peerId, omittable: true, nullable: true), .init("minDate", .int32, omittable: true, nullable: true), .init("maxDate", .int32, omittable: true, nullable: true), .init("scope", .searchScope, omittable: true), .init("folderId", .int32, omittable: true, nullable: true)]
        case .searchGifs: return [.init("query", .string), .init("cursor", .cursor, omittable: true, nullable: true)]
        case .searchHashtag: return [.init("hashtag", .string), .init("peerId", .peerId, omittable: true, nullable: true), .init("count", .count, omittable: true), .init("cursor", .cursor, omittable: true, nullable: true)]
        case .searchMessages: return [.init("query", .string), .init("filter", .searchFilter, omittable: true), .init("peerId", .peerId, omittable: true, nullable: true), .init("count", .count, omittable: true), .init("cursor", .cursor, omittable: true, nullable: true), .init("fromPeerId", .peerId, omittable: true, nullable: true), .init("minDate", .int32, omittable: true, nullable: true), .init("maxDate", .int32, omittable: true, nullable: true), .init("scope", .searchScope, omittable: true), .init("folderId", .int32, omittable: true, nullable: true)]
        case .searchRanked: return [.init("query", .string), .init("peerIds", .peerIds, omittable: true, nullable: true), .init("filter", .searchFilter, omittable: true), .init("minDate", .int32, omittable: true, nullable: true), .init("maxDate", .int32, omittable: true, nullable: true), .init("count", .count, omittable: true), .init("cursor", .cursor, omittable: true, nullable: true)]
        case .starsTransactions: return [.init("direction", .starsDirection, omittable: true), .init("cursor", .cursor, omittable: true, nullable: true), .init("count", .starsCount, omittable: true)]
        case .stickersArchivedPacks: return [.init("namespace", .stickerNamespace, omittable: true)]
        case .stickersCachedPack: return [.init("reference", .packName), .init("forceRemote", .bool)]
        case .stickersEmojiCategories: return [.init("kind", .emojiCategoryKind, omittable: true)]
        case .stickersInlineFiles, .stickersLocalInlineFiles: return [.init("fileIds", .int64s)]
        case .stickersInstalledItems: return [.init("namespace", .packNamespace)]
        case .stickersIsGifSaved, .stickersIsSaved: return [.init("id", .mediaId)]
        case .stickersLoadPack: return [.init("reference", .packName), .init("forceActualized", .bool), .init("ignoreCache", .bool, omittable: true)]
        case .stickersPacks: return [.init("namespace", .packNamespace, omittable: true)]
        case .stickersSearch: return [.init("query", .string, nullable: true), .init("emoticon", .strings), .init("inputLanguageCode", .string, omittable: true), .init("scope", .stickerScope, omittable: true)]
        case .stickersSearchEmoji: return [.init("query", .string, nullable: true), .init("emoticon", .strings), .init("inputLanguageCode", .string, omittable: true)]
        case .stickersSearchEmojiKeywords: return [.init("inputLanguageCode", .string), .init("query", .string), .init("completeMatch", .bool)]
        case .stickersSuggestPackName: return [.init("title", .string)]
        case .stickersValidatePackName: return [.init("shortName", .string)]
        case .storiesGet, .storiesLink: return [.init("peerId", .peerId), .init("id", .int32)]
        case .storiesPeerReady: return [.init("id", .peerId), .init("minId", .int32)]
        case .storiesPendingId: return [.init("peerId", .peerId), .init("stableId", .int32)]
        case .storiesSubscriptions: return [.init("isHidden", .bool), .init("tempKeepNewlyArchived", .bool, omittable: true)]
        case .storiesUploadProgress: return [.init("stableId", .int32)]
        case .themesChatThemes: return [.init("forceUpdate", .bool, omittable: true), .init("onlyCached", .bool, omittable: true)]
        case .themesList, .themesWallpapers: return [.init("forceUpdate", .bool, omittable: true)]
        }
    }

    public var resultType: String {
        switch self {
        case .analyticsMessageStats: return "MessageAnalytics"
        case .botsAttachMenu: return "[AttachMenuBot]"
        case .botsCanSendMessages, .chatsCanCreatePublicChannel, .chatsFoldersSynced, .chatsIsInCollapsedCommunity, .chatsRequiresPremium, .messagesHasSavedPeers, .stickersIsGifSaved, .stickersIsSaved, .storiesPeerReady: return "Bool"
        case .botsCommands: return "PeerCommands"
        case .botsRecentApps, .chatsLeaveFolderSuggestions, .chatsLocalChannelIds, .chatsUnreadPeerIds, .contactsTopIds: return "[EnginePeer.Id]"
        case .botsRecentInline: return "[(EnginePeer, Double)]"
        case .botsRecommended: return "RecommendedBots?"
        case .botsRecommendedAppIds, .chatsRecommendedChannelIds: return "[EnginePeer.Id]?"
        case .botsUsernameAvailability: return "BotUsernameAvailability"
        case .callsCachedDisplayPeers: return "[FoundPeer]"
        case .callsCurrent: return "EngineGroupCallDescription?"
        case .callsHistory: return "CallHistoryPage"
        case .callsServerTime: return "Int64"
        case .chatsAdministeredPublicChannels: return "[TelegramAdminedPublicChannel]"
        case .chatsBoostStatus: return "ChannelBoostStatus?"
        case .chatsBoostsAndPremium: return "ChatBoostAndPremiumStatus"
        case .chatsCommunities, .chatsDiscussionGroups, .chatsSearchMembers, .contactsCloseFriends, .reactionsSendAsChannels, .storiesSendAsChannels: return "[EnginePeer]"
        case .chatsCommunitiesState: return "CommunitiesState"
        case .chatsFiltered, .chatsFolderChats, .chatsList: return "ChatListPage"
        case .chatsFolderStatus: return "(filters: [ChatListFilter], synchronized: Bool)"
        case .chatsFolderUpdates: return "ChatFolderUpdates?"
        case .chatsFolders, .chatsWatchFolders: return "[ChatListFilter]"
        case .chatsInactiveChannels: return "[InactiveChannel]"
        case .chatsLastMessages, .messagesRecent: return "[Message]"
        case .chatsMembers: return "MembersPage"
        case .chatsNextOwner, .messagesAuthor, .profileFindChannel, .profilePeer, .profileSelf: return "EnginePeer?"
        case .chatsOnlineCount: return "Int32"
        case .chatsPeerUnread: return "PeerUnread"
        case .chatsPeers: return "([EnginePeer], Bool)"
        case .chatsPinnedIds: return "[PeerId]"
        case .chatsPinnedTopics: return "[Int64]"
        case .chatsRecentPeers: return "RecentPeers"
        case .chatsRecentSearches: return "[RecentlySearchedPeer]"
        case .chatsRecommendedChannels: return "RecommendedChannels?"
        case .chatsSearchForumTopics: return "[EngineChatList.Item]"
        case .chatsSearchLocalPeers, .searchChats: return "[EngineRenderedPeer]"
        case .chatsSendAsPeers, .storiesSendAsPeers: return "[SendAsPeer]"
        case .chatsSuggestions: return "[PeerSpecificServerProvidedSuggestion]"
        case .chatsThreads: return "([(id: Int64, peer: EnginePeer?, data: MessageHistoryThreadData?)], Bool)"
        case .chatsUnreadSummary: return "UnreadSummary"
        case .chatsUsernameAssignment: return "ChannelAddressNameAssignmentAvailability"
        case .contactsList: return "EngineContactList"
        case .contactsPage: return "ContactPage"
        case .contactsSearch: return "([EnginePeer], [EnginePeer.Id: EnginePeer.Presence])"
        case .contactsWithPresence: return "[ContactWithPresence]"
        case .eventsOnCall: return "CallEvent"
        case .eventsOnChatListChange: return "ChatListChangeEvent"
        case .eventsOnDelete: return "DeleteEvent"
        case .eventsOnEdit: return "EditEvent"
        case .eventsOnNewMessage: return "NewMessageEvent"
        case .eventsOnReaction: return "ReactionEvent"
        case .eventsOnReadState: return "ReadStateEvent"
        case .eventsOnStoryPosted: return "StoryPostedEvent"
        case .eventsOnTyping: return "TypingEvent"
        case .feedInterests: return "EngineInterestCategories?"
        case .feedSearch: return "[EngineFeedEntry]?"
        case .giftsCachedCollectible: return "StarGift.UniqueGift?"
        case .giftsCatalog: return "[StarGift]?"
        case .giftsCollectible: return "StarGift.UniqueGift"
        case .giftsPeer: return "ProfileGiftsPage"
        case .giftsPeerCount, .messagesSavedPeersCount, .messagesSearchCount, .searchCount: return "Int?"
        case .giftsUpgradeAttributes: return "[StarGift.UniqueGift.Attribute]?"
        case .localizationCountries: return "[Country]"
        case .localizationDeepLinkInfo: return "DeepLinkInfo?"
        case .localizationPreview: return "LocalizationInfo"
        case .localizationSuggestion: return "SuggestedLocalizationInfo"
        case .messagesActiveLiveLocations, .messagesFailedGroup, .messagesGroup: return "[EngineMessage]"
        case .messagesAround: return "MessageWindowPage"
        case .messagesByLink: return "ResolvedMessage?"
        case .messagesContext: return "MessageContextWindow"
        case .messagesDownload, .messagesGet, .messagesTop, .messagesWatch: return "EngineMessage?"
        case .messagesFindAtTime: return "MessageId?"
        case .messagesForDay: return "MessageDayPage"
        case .messagesHistory, .messagesPinned, .messagesThread, .messagesUnread, .messagesUnseenMentions, .messagesUnseenReactions, .messagesUnseenReplies, .savedMessagesMessages: return "MessagePage"
        case .messagesInRange: return "MessageRangePage"
        case .messagesLink, .stickersSuggestPackName, .storiesLink: return "String?"
        case .messagesLinkPreviews: return "LinkPreviewPage"
        case .messagesLoad: return "GetMessagesResult"
        case .messagesLocallyDeleted, .messagesRemotelyDeleted: return "[EngineMessage.Id]"
        case .messagesLookupCorrelationId: return "EngineMessage.Id?"
        case .messagesMedia: return "MediaMessagePage"
        case .messagesMediaCounts: return "MediaCounts"
        case .messagesPeerLiveLocations: return "(EnginePeer?, [EngineMessage])"
        case .messagesQuickReplies: return "ShortcutMessageList"
        case .messagesReactors: return "MessageReactorsPage"
        case .messagesReadReceipts: return "ReadReceipts"
        case .messagesReadStats: return "MessageReadStats?"
        case .messagesRecentHashtags, .messagesTranscriptionLanguages, .profileDismissedSuggestions: return "[String]"
        case .messagesResolveLink: return "TelegramResolvedMessageLink?"
        case .messagesSavedPeerHead: return "EnginePeer.Id?"
        case .messagesSearch, .messagesSearchHashtag: return "(SearchMessagesResult, SearchMessagesState)"
        case .messagesStyleExample: return "TelegramAIComposeToneExample?"
        case .messagesSummarize: return "MessageSummaryResult"
        case .messagesSummary: return "MessageSummary?"
        case .messagesThreadInfo: return "MessageHistoryThreadData?"
        case .messagesThreadTree: return "ThreadTree"
        case .messagesTranslate: return "MessageTranslation"
        case .messagesTranslationAvailability: return "TranslationAvailability"
        case .messagesUnseenCounters: return "UnseenCounters"
        case .messagesWindow: return "PaginationWindowPage"
        case .profileCollectibleUsername: return "CollectibleUsernameInfo?"
        case .profileCommonChats: return "CommonChatsPage"
        case .profileInfo: return "PeerInfo?"
        case .profileNotificationSounds: return "NotificationSoundList?"
        case .profilePhotos: return "[TelegramPeerPhoto]"
        case .profilePresence: return "Presence?"
        case .profileResolveUsername: return "ResolvePeerResult"
        case .profileSavedMusicIds: return "Set<Int64>?"
        case .profileSearchRemotePeers: return "([FoundPeer], [FoundPeer])"
        case .profileSimilarity: return "PeerSimilarity"
        case .profileSupportId: return "PeerId?"
        case .profileTimeZones: return "TimeZoneList?"
        case .profileUsernameAvailability: return "AddressNameAvailability"
        case .profileUsernames: return "PeerUsernames"
        case .profileValidateUsername, .stickersValidatePackName: return "AddressNameValidationStatus"
        case .reactionsAvailable: return "AvailableReactions?"
        case .reactionsMessageEffects: return "AvailableMessageEffects?"
        case .savedMessagesTagCounts: return "[SavedTagCount]"
        case .savedMessagesTags: return "([SavedMessageTags.Tag], [Int64: TelegramMediaFile])"
        case .searchGifs: return "GifSearchPage"
        case .searchHashtag, .searchMessages: return "SearchMessagesPage"
        case .searchRanked: return "RankedSearchPage"
        case .starsBalance: return "StarsBalance"
        case .starsTransactions: return "StarsTransactionsPage"
        case .statsCanView: return "StatsEligibility"
        case .statsChannel: return "ChannelStats?"
        case .statsGroup: return "GroupStats?"
        case .statsMessage: return "MessageStats?"
        case .stickersArchivedPacks: return "[ArchivedStickerPackItem]"
        case .stickersCachedPack: return "CachedStickerPackResult"
        case .stickersEmojiCategories: return "EmojiSearchCategories?"
        case .stickersFeaturedPacks: return "[FeaturedStickerPack]"
        case .stickersGreeting: return "FoundStickerItem?"
        case .stickersInlineFiles, .stickersLocalInlineFiles: return "[Int64: TelegramMediaFile]"
        case .stickersInstalledItems: return "[EngineRawItemCollectionItem]"
        case .stickersLoadPack: return "LoadedStickerPack"
        case .stickersMyPacks: return "[(StickerPackCollectionInfo, StickerPackItem?)]"
        case .stickersPacks: return "[EngineRawItemCollectionInfoEntry]"
        case .stickersPeerEmojiPack, .stickersPeerPack: return "PeerSpecificStickerPackData"
        case .stickersRecent, .stickersSaved, .stickersSavedGifs: return "[Media]"
        case .stickersSearch: return "(items: [FoundStickerItem], isFinalResult: Bool)"
        case .stickersSearchEmoji: return "(items: [TelegramMediaFile], isFinalResult: Bool)"
        case .stickersSearchEmojiKeywords: return "[EmojiKeywordItem]"
        case .stickersSearchEmojiPacks, .stickersSearchPacks, .stickersSearchRemoteEmojiPacks, .stickersSearchRemotePacks: return "FoundStickerSets"
        case .storiesAllUploadProgress: return "[EnginePeer.Id: Float]"
        case .storiesGet: return "EngineStoryItem?"
        case .storiesPeerActive: return "PeerActiveStories"
        case .storiesPeerArchive, .storiesPeerPinned: return "PeerStoryListPage"
        case .storiesPeerStats: return "PeerStoryStats?"
        case .storiesPendingId: return "Int32?"
        case .storiesPendingUploads: return "[Int32: Float]"
        case .storiesSubscriptions: return "EngineStorySubscriptions"
        case .storiesUploadEvents: return "(Int32, Int32)"
        case .storiesUploadProgress: return "Float"
        case .themesChatThemes, .themesList: return "[TelegramTheme]"
        case .themesWallpapers: return "[TelegramWallpaper]"
        }
    }

    public var summary: String {
        let frequency: String
        switch delivery {
        case .live: frequency = "Live updates."
        case .progressive: frequency = "Progressive results."
        case .once: frequency = "One result."
        case .sync: frequency = "One local result."
        }
        return "\(frequency) \(resultType). Permission \(permission.rawValue)." + (Self.descriptions[self].map { " " + $0 } ?? "")
    }

    public static let descriptions: [Self: String] = [
        .chatsFiltered: "The chat list filtered to unread, muted, groups, channels, bots, contacts or a folder.",
        .chatsLastMessages: "The latest messages of one chat, updated as they arrive or change.",
        .chatsList: "The main or archived chat list with unread counts, by pages.",
        .chatsPeerUnread: "Unread count of one chat, with its marked-unread and mute state.",
        .chatsUnreadPeerIds: "Ids of the chats with unread messages in a folder.",
        .chatsUnreadSummary: "Unread count of messages and chats across the account, with and without muted chats.",
        .messagesHistory: "The message history of one chat, from the newest back, by pages.",
        .messagesPinned: "Pinned messages of one chat, by pages.",
        .messagesUnread: "Unread incoming messages of all chats, newest first, by pages.",
        .messagesUnseenCounters: "Counts of the unseen mentions, reactions and poll votes in one chat.",
        .messagesUnseenMentions: "Unread mentions of you in one chat, newest first, by pages.",
        .messagesUnseenReactions: "Messages of one chat with reactions you have not seen, by pages.",
        .searchChats: "Finds chats by name.",
        .searchMessages: "Searches messages in one chat or everywhere by text, media, sender and date.",
    ]
}
