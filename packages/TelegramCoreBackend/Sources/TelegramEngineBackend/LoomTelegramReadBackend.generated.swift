import LoomApp
import LoomTelegramAPI
import SwiftSignalKit
import TelegramCore

extension LoomTelegramEngineReadBackend {
    func startEngine(_ source: TelegramReadSource, arguments: TelegramReadArguments, visibility: LoomTelegramReadVisibility,
                     emit: @escaping (Value) -> Void, complete: @escaping () -> Void) -> () -> Void {
        func bind<T, E>(_ signal: Signal<T, E>, _ transform: @escaping (T) -> Value) -> () -> Void {
            observe(signal |> map(transform), once: source.delivery == .once, emit: emit, complete: complete)
        }
        func bind<E>(_ signal: Signal<Value, E>) -> () -> Void {
            observe(signal, once: source.delivery == .once, emit: emit, complete: complete)
        }
        switch source {
        case .analyticsMessageStats: return bind(messageAnalytics(peerId: (arguments.peerId(0).map(peerID))!, from: arguments.int32(1), to: arguments.int32(2), maxMessages: arguments.integer(3) ?? 2000, topWordsLimit: arguments.integer(4) ?? 20))
        case .botsAttachMenu: return bind(engine.messages.attachMenuBots()) { value in projectList(value) { project($0) } }
        case .botsCanSendMessages: return bind(engine.messages.canBotSendMessages(botId: (arguments.peerId(0).map(peerID))!), project)
        case .botsCommands: return bind(engine.peers.peerCommands(id: (arguments.peerId(0).map(peerID))!), project)
        case .botsRecentApps: return bind(engine.peers.recentApps()) { value in projectList(value) { project($0) } }
        case .botsRecentInline: return bind(liveRecentInlineBots())
        case .botsRecommended: return bind(engine.peers.recommendedBots(peerId: (arguments.peerId(0).map(peerID))!)) { value in projectOptional(value) { project($0) } }
        case .botsRecommendedAppIds: return bind(engine.peers.recommendedAppPeerIds()) { value in projectOptional(value) { projectList($0) { project($0) } } }
        case .botsUsernameAvailability: return bind(engine.peers.checkBotUsername((arguments.string(0))!), project)
        case .callsCachedDisplayPeers: return bind(engine.calls.cachedGroupCallDisplayAsAvailablePeers(peerId: (arguments.peerId(0).map(peerID))!)) { value in projectList(value) { project($0) } }
        case .callsCurrent: return bind(engine.data.subscribe(EngineItem.Peer.GroupCallDescription(id: (arguments.peerId(0).map(peerID))!))) { value in projectOptional(value) { project($0) } }
        case .callsHistory: return bind(callHistory(scope: arguments.string(0) ?? "all", count: arguments.integer(1) ?? 30, cursor: arguments.messageCursor(2), visibility: visibility))
        case .callsServerTime: return bind(engine.calls.serverTime(), project)
        case .chatsAdministeredPublicChannels: return bind(engine.peers.adminedPublicChannels(scope: .all)) { value in projectList(value) { project($0) } }
        case .chatsBoostStatus: return bind(engine.peers.getChannelBoostStatus(peerId: (arguments.peerId(0).map(peerID))!)) { value in projectOptional(value) { project($0) } }
        case .chatsBoostsAndPremium: return bind(chatBoostsAndPremium(peerId: (arguments.peerId(0).map(peerID))!))
        case .chatsCanCreatePublicChannel: return bind(engine.peers.checkPublicChannelCreationAvailability(location: arguments.bool(0) ?? false), project)
        case .chatsCommunities: return bind(liveCommunities()) { value in projectList(value) { project($0) } }
        case .chatsCommunitiesState: return bind(engine.peers.updatedCommunitiesState()) { value in projectCommunitiesState(value) }
        case .chatsDiscussionGroups: return bind(engine.peers.availableGroupsForChannelDiscussion()) { value in projectList(value) { project($0) } }
        case .chatsFiltered: return bind(filteredChatList(filter: arguments.string(0) ?? "all", folderId: arguments.int32(1), count: arguments.integer(2) ?? 30, cursor: arguments.chatCursor(3), visibility: visibility))
        case .chatsFolderChats: return bind(filteredChatList(filter: "folder", folderId: (arguments.int32(0))!, count: arguments.integer(1) ?? 30, cursor: arguments.chatCursor(2), visibility: visibility))
        case .chatsFolderStatus: return bind(engine.peers.updatedChatListFiltersInfo()) { value in .record(["folders": projectList(value.filters, project), "synced": .bool(value.synchronized)]) }
        case .chatsFolderUpdates: return bind(engine.peers.subscribedChatFolderUpdates(folderId: (arguments.int32(0))!)) { value in projectOptional(value) { project($0) } }
        case .chatsFolders: return bind(engine.peers.updatedChatListFilters()) { value in projectList(value) { project($0) } }
        case .chatsFoldersSynced: return bind(engine.peers.chatListFiltersAreSynced(), project)
        case .chatsInactiveChannels: return bind(engine.peers.inactiveChannelList()) { value in projectList(value) { project($0) } }
        case .chatsIsInCollapsedCommunity: return bind(engine.data.isHiddenByCollapsedCommunity((arguments.peerId(0).map(peerID))!), project)
        case .chatsLastMessages: return bind(lastMessages((arguments.peerId(0).map(peerID))!, count: arguments.integer(1) ?? 30)) { value in projectList(value, project) }
        case .chatsLeaveFolderSuggestions: return bind(engine.peers.requestLeaveChatFolderSuggestions(folderId: (arguments.int32(0))!)) { value in projectList(value) { project($0) } }
        case .chatsList: return bind(liveChatList(group: arguments.string(0).map(chatGroup) ?? .root, filterPredicate: nil, count: arguments.integer(1) ?? 30, cursor: arguments.chatCursor(2), visibility: visibility))
        case .chatsLocalChannelIds: return bind(liveLocalChannelIds()) { value in projectList(value) { project($0) } }
        case .chatsMembers: return bind(peerMembers(peerId: (arguments.peerId(0).map(peerID))!, filter: arguments.string(1) ?? "recent", query: arguments.string(2), offset: TelegramReadOffsetCursor.offset(arguments.string(5)) ?? arguments.int32(3) ?? 0, count: arguments.int32(4) ?? 50))
        case .chatsNextOwner: return bind(engine.peers.getFutureCreatorAfterLeave(peerId: (arguments.peerId(0).map(peerID))!)) { value in projectOptional(value) { project($0) } }
        case .chatsOnlineCount: return bind(engine.peers.chatOnlineMembers(peerId: (arguments.peerId(0).map(peerID))!), project)
        case .chatsPeerUnread: return bind(peerUnread((arguments.peerId(0).map(peerID))!))
        case .chatsPeers: return bind(engine.messages.chatListPeers(group: arguments.string(0).map(chatGroup) ?? .root, filterPredicate: nil, count: arguments.integer(1) ?? 30)) { value in .record(["peers": peers(value.0), "hasEarlier": .bool(value.1)]) }
        case .chatsPinnedIds: return bind(engine.loomReadPinnedChatIds((arguments.string(0).map(chatGroup) ?? .root)._asGroup()) |> distinctUntilChanged) { value in projectList(value, project) }
        case .chatsPinnedTopics: return bind(engine.loomReadPinnedTopics((arguments.peerId(0).map(peerID))!) |> distinctUntilChanged) { value in projectList(value) { project($0) } }
        case .chatsRecentPeers: return bind(engine.peers.recentPeers(), project)
        case .chatsRecentSearches: return bind(engine.peers.recentlySearchedPeers()) { value in projectList(value) { project($0) } }
        case .chatsRecommendedChannelIds: return bind(engine.peers.recommendedChannelPeerIds(peerId: arguments.peerId(0).map(peerID))) { value in projectOptional(value) { projectList($0) { project($0) } } }
        case .chatsRecommendedChannels: return bind(engine.peers.recommendedChannels(peerId: arguments.peerId(0).map(peerID))) { value in projectOptional(value) { project($0) } }
        case .chatsRequiresPremium: return bind(engine.peers.subscribeIsPremiumRequiredForMessaging(id: (arguments.peerId(0).map(peerID))!), project)
        case .chatsSearchForumTopics: return bind(engine.messages.searchForumTopics(peerId: (arguments.peerId(0).map(peerID))!, query: arguments.string(1), iconEmojiId: arguments.int64(2))) { value in projectList(value) { project($0) } }
        case .chatsSearchLocalPeers: return bind(engine.contacts.searchLocalPeers(query: (arguments.string(0))!, scope: .everywhere, predicate: nil)) { value in projectList(value) { project($0) } }
        case .chatsSearchMembers: return bind(engine.peers.searchGroupMembers(peerId: (arguments.peerId(0).map(peerID))!, query: (arguments.string(1))!)) { value in projectList(value) { project($0) } }
        case .chatsSendAsPeers: return bind(engine.peers.sendAsAvailablePeers(peerId: (arguments.peerId(0).map(peerID))!)) { value in projectList(value) { project($0) } }
        case .chatsSuggestions: return bind(engine.notices.getPeerSpecificServerProvidedSuggestions(peerId: (arguments.peerId(0).map(peerID))!)) { value in projectList(value) { project($0) } }
        case .chatsThreads: return bind(engine.messages.peerThreads(peerId: (arguments.peerId(0).map(peerID))!, isMonoforum: arguments.bool(1) ?? false)) { value in projectPeerThreads(value) }
        case .chatsUnreadPeerIds: return bind(liveUnreadPeerIds(group: arguments.string(0).map(chatGroup) ?? .root)) { value in projectList(value) { project($0) } }
        case .chatsUnreadSummary: return bind(unreadSummary())
        case .chatsUsernameAssignment: return bind(engine.peers.channelAddressNameAssignmentAvailability(peerId: arguments.peerId(0).map(peerID)), project)
        case .chatsWatchFolders: return bind(engine.peers.updatedChatListFilters()) { value in projectList(value) { project($0) } }
        case .contactsCloseFriends: return bind(engine.data.subscribe(TelegramEngine.EngineData.Item.Contacts.CloseFriends())) { value in projectList(value) { project($0) } }
        case .contactsList: return bind(engine.data.subscribe(TelegramEngine.EngineData.Item.Contacts.List(includePresences: false))) { value in peers(value.peers) }
        case .contactsPage: return bind(contactsPage(count: arguments.integer(0) ?? 50, cursor: arguments.string(1), withPresence: arguments.bool(2) ?? false))
        case .contactsSearch: return bind(engine.contacts.searchContacts(query: (arguments.string(0))!)) { value in peers(value.0) }
        case .contactsTopIds: return bind(engine.data.subscribe(TelegramEngine.EngineData.Item.Contacts.Top())) { value in projectList(value) { project($0) } }
        case .contactsWithPresence: return bind(engine.data.subscribe(TelegramEngine.EngineData.Item.Contacts.List(includePresences: true))) { value in projectContactsWithPresence(value) }
        case .eventsOnCall: return bind(eventStream(kind: .call, scope: arguments.string(0) ?? "all", visibility: visibility))
        case .eventsOnChatListChange: return bind(eventStream(kind: .chatListChange, folder: arguments.string(0).map(chatGroup), visibility: visibility))
        case .eventsOnDelete: return bind(eventStream(kind: .delete, peerId: arguments.peerId(0).map(peerID), visibility: visibility))
        case .eventsOnEdit: return bind(eventStream(kind: .edit, peerId: arguments.peerId(0).map(peerID), visibility: visibility))
        case .eventsOnNewMessage: return bind(eventStream(kind: .newMessage, filter: arguments.string(0) ?? "all", peerId: arguments.peerId(1).map(peerID), incomingOnly: arguments.bool(2) ?? false, hasMedia: arguments.bool(3), query: arguments.string(4), minLength: arguments.integer(5), visibility: visibility))
        case .eventsOnReaction: return bind(eventStream(kind: .reaction, peerId: arguments.peerId(0).map(peerID), messageId: arguments.messageId(1).map(messageID), visibility: visibility))
        case .eventsOnReadState: return bind(eventStream(kind: .readState, peerId: arguments.peerId(0).map(peerID), visibility: visibility))
        case .eventsOnStoryPosted: return bind(eventStream(kind: .storyPosted, peerId: arguments.peerId(0).map(peerID), visibility: visibility))
        case .eventsOnTyping: return bind(eventStream(kind: .typing, peerId: arguments.peerId(0).map(peerID), visibility: visibility))
        case .feedInterests: return bind(engine.feed.interestCategories()) { value in projectOptional(value) { project($0) } }
        case .feedSearch: return bind(engine.feed.searchForYouPosts(query: (arguments.string(0))!, limit: (arguments.int32(1))!)) { value in projectOptional(value) { projectList($0) { project($0) } } }
        case .giftsCachedCollectible: return bind(engine.payments.cachedUniqueStarGift(slug: (arguments.string(0))!)) { value in projectOptional(value) { project($0) } }
        case .giftsCatalog: return bind(engine.payments.cachedStarGifts()) { value in projectOptional(value) { projectList($0) { project($0) } } }
        case .giftsCollectible: return bind(engine.payments.getUniqueStarGift(slug: (arguments.string(0))!), project)
        case .giftsPeer: return bind(peerProfileGifts(peerId: (arguments.peerId(0).map(peerID))!, filter: arguments.string(1) ?? "all", sort: arguments.string(2) ?? "date", count: arguments.int32(3) ?? 36))
        case .giftsPeerCount: return bind(peerGiftCount((arguments.peerId(0).map(peerID))!)) { value in projectOptional(value, project) }
        case .giftsUpgradeAttributes: return bind(engine.payments.getStarGiftUpgradeAttributes(giftId: (arguments.int64(0))!)) { value in projectOptional(value) { projectList($0) { project($0) } } }
        case .localizationCountries: return bind(engine.localization.getCountriesList(accountManager: accountManager, langCode: arguments.string(0), forceUpdate: arguments.bool(1) ?? false)) { value in projectList(value) { project($0) } }
        case .localizationDeepLinkInfo: return bind(engine.resolve.getDeepLinkInfo(path: (arguments.string(0))!)) { value in projectOptional(value) { project($0) } }
        case .localizationPreview: return bind(engine.localization.requestLocalizationPreview(identifier: (arguments.string(0))!), project)
        case .localizationSuggestion: return bind(engine.localization.suggestedLocalizationInfo(languageCode: (arguments.string(0))!, extractKeys: (arguments.strings(1))!), project)
        case .messagesActiveLiveLocations: return bind(engine.messages.activeLiveLocationMessages()) { value in projectList(value) { project($0) } }
        case .messagesAround: return bind(messagesAround(peerId: (arguments.peerId(0).map(peerID))!, messageId: (arguments.messageId(1).map(messageID))!, count: arguments.integer(2) ?? 30))
        case .messagesAuthor: return bind(engine.messages.requestMessageAuthor(id: (arguments.messageId(0).map(messageID))!)) { value in projectOptional(value) { project($0) } }
        case .messagesByLink: return bind(messageByLink((arguments.messageLink(0))!, visibility: visibility))
        case .messagesContext: return bind(messageContextWindow(peerId: (arguments.peerId(0).map(peerID))!, messageId: (arguments.messageId(1).map(messageID))!, before: arguments.integer(2) ?? 10, after: arguments.integer(3) ?? 10))
        case .messagesDownload: return bind(engine.messages.downloadMessage(messageId: (arguments.messageId(0).map(messageID))!)) { value in projectOptional(value) { project($0) } }
        case .messagesFailedGroup: return bind(engine.messages.failedMessageGroup(id: (arguments.messageId(0).map(messageID))!)) { value in projectList(value) { project($0) } }
        case .messagesFindAtTime: return bind(engine.messages.searchMessageIdByTimestamp(peerId: (arguments.peerId(0).map(peerID))!, threadId: arguments.int64(1), timestamp: (arguments.int32(2))!)) { value in projectOptional(value) { project($0) } }
        case .messagesForDay: return bind(messagesForDay(peerId: (arguments.peerId(0).map(peerID))!, date: (arguments.dayDate(1))!, tzOffset: arguments.int32(2) ?? 0, count: arguments.integer(3) ?? 50, cursor: arguments.messageCursor(4)))
        case .messagesGet: return bind(engine.data.get(TelegramEngine.EngineData.Item.Messages.Message(id: (arguments.messageId(0).map(messageID))!))) { value in projectOptional(value) { project($0) } }
        case .messagesGroup: return bind(engine.data.subscribe(TelegramEngine.EngineData.Item.Messages.MessageGroup(id: (arguments.messageId(0).map(messageID))!))) { value in projectList(value) { project($0) } }
        case .messagesHasSavedPeers: return bind(engine.messages.savedMessagesHasPeersOtherThanSaved(), project)
        case .messagesHistory: return bind(historyPage(location: .peer(peerId: (arguments.peerId(0).map(peerID))!, threadId: nil), tag: nil, count: arguments.integer(1) ?? 30, cursor: arguments.messageCursor(2)))
        case .messagesInRange: return bind(messagesInRange(peerId: (arguments.peerId(0).map(peerID))!, from: (arguments.int32(1))!, to: (arguments.int32(2))!, count: arguments.integer(3) ?? 50, cursor: arguments.messageCursor(4)))
        case .messagesLink: return bind(engine.messages.exportMessageLink(peerId: (arguments.peerId(0).map(peerID))!, messageId: (arguments.messageId(1).map(messageID))!, isThread: arguments.bool(2) ?? false)) { value in projectOptional(value) { project($0) } }
        case .messagesLinkPreviews: return bind(messageLinkPreviews(peerId: (arguments.peerId(0).map(peerID))!, messageId: arguments.messageId(1).map(messageID), count: arguments.integer(2) ?? 30, cursor: arguments.messageCursor(3)))
        case .messagesLoad: return bind(engine.messages.getMessagesLoadIfNecessary((arguments.messageIds(0)?.map(messageID))!, strategy: .cloud(skipLocal: false)), project)
        case .messagesLocallyDeleted:
            let value = engine.messages.synchronouslyIsMessageDeletedInteractively(ids: (arguments.messageIds(0)?.map(messageID))!)
            emit(projectList(value) { project($0) })
            complete()
            return {}
        case .messagesLookupCorrelationId:
            let value = engine.messages.synchronouslyLookupCorrelationId(correlationId: (arguments.int64(0))!)
            emit(projectOptional(value) { project($0) })
            complete()
            return {}
        case .messagesMedia: return bind(mediaMessages(peerId: (arguments.peerId(0).map(peerID))!, filter: arguments.string(1) ?? "media", count: arguments.integer(2) ?? 50, cursor: arguments.messageCursor(3)))
        case .messagesMediaCounts: return bind(mediaCounts((arguments.peerId(0).map(peerID))!))
        case .messagesPeerLiveLocations: return bind(engine.messages.topPeerActiveLiveLocationMessages(peerId: (arguments.peerId(0).map(peerID))!)) { value in .record(["peer": projectOptional(value.0, project), "messages": projectList(value.1, project)]) }
        case .messagesPinned: return bind(historyPage(location: .peer(peerId: (arguments.peerId(0).map(peerID))!, threadId: nil), tag: .tag(.pinned), count: arguments.integer(1) ?? 50, cursor: arguments.messageCursor(2)))
        case .messagesQuickReplies: return bind(engine.accountData.shortcutMessageList(onlyRemote: arguments.bool(0) ?? false), project)
        case .messagesReactors: return bind(messageReactors(messageId: (arguments.messageId(0).map(messageID))!, reaction: arguments.string(1), count: arguments.integer(2) ?? 50, cursor: arguments.string(3)))
        case .messagesReadReceipts: return bind(messageReadReceipts(messageId: (arguments.messageId(0).map(messageID))!))
        case .messagesReadStats: return bind(engine.messages.messageReadStats(id: (arguments.messageId(0).map(messageID))!)) { value in projectOptional(value) { project($0) } }
        case .messagesRecent: return bind(recentTextMessages(count: arguments.integer(0) ?? 40, visibility: visibility))
        case .messagesRecentHashtags: return bind(engine.messages.recentlyUsedHashtags()) { value in projectList(value) { project($0) } }
        case .messagesRemotelyDeleted:
            let value = engine.messages.synchronouslyIsMessageDeletedRemotely(ids: (arguments.messageIds(0)?.map(messageID))!)
            emit(projectList(value) { project($0) })
            complete()
            return {}
        case .messagesResolveLink: return bind(engine.peers.resolveMessageLink(slug: (arguments.string(0))!)) { value in projectOptional(value) { project($0) } }
        case .messagesSavedPeerHead: return bind(engine.messages.savedMessagesPeerListHead()) { value in projectOptional(value) { project($0) } }
        case .messagesSavedPeersCount: return bind(engine.messages.savedMessagesPeersStats()) { value in projectOptional(value) { project($0) } }
        case .messagesSearch: return bind(legacySearchMessages(location: searchLocation(arguments.peerId(0)), query: (arguments.string(1))!, count: arguments.int32(2) ?? 50, visibility: visibility))
        case .messagesSearchCount: return bind(engine.messages.getSearchMessageCount(location: searchLocation(arguments.peerId(0)), query: (arguments.string(1))!)) { value in projectOptional(value) { project($0) } }
        case .messagesSearchHashtag: return bind(engine.messages.searchHashtagPosts(hashtag: (arguments.string(0))!, state: nil, limit: arguments.int32(1) ?? 50)) { value in project(value.0) }
        case .messagesStyleExample: return bind(engine.messages.getAIComposeToneExample(slug: (arguments.string(0))!, num: (arguments.int32(1))!)) { value in projectOptional(value) { project($0) } }
        case .messagesSummarize: return bind(summarizeMessage(messageId: (arguments.messageId(0).map(messageID))!, toLang: arguments.string(1)))
        case .messagesSummary: return bind(engine.data.subscribe(EngineItem.Messages.Message(id: (arguments.messageId(0).map(messageID))!))) { value in projectOptional(value, projectMessageSummary) }
        case .messagesThread: return bind(threadMessages(peerId: (arguments.peerId(0).map(peerID))!, threadId: (arguments.int64(1))!, count: arguments.integer(2) ?? 30, cursor: arguments.messageCursor(3), visibility: visibility))
        case .messagesThreadInfo: return bind(threadInfo(peerId: (arguments.peerId(0).map(peerID))!, threadId: (arguments.int64(1))!, visibility: visibility))
        case .messagesThreadTree: return bind(messageThreadTree(peerId: (arguments.peerId(0).map(peerID))!, rootMessageId: (arguments.messageId(1).map(messageID))!, maxDepth: arguments.integer(2) ?? 4, maxNodes: arguments.integer(3) ?? 100))
        case .messagesTop: return bind(engine.data.subscribe(TelegramEngine.EngineData.Item.Messages.TopMessage(id: (arguments.peerId(0).map(peerID))!))) { value in projectOptional(value) { project($0) } }
        case .messagesTranscriptionLanguages: return bind(engine.messages.getTranscriptionLanguages(peerId: arguments.peerId(0).map(peerID))) { value in projectList(value) { project($0) } }
        case .messagesTranslate: return bind(translateMessage(messageId: (arguments.messageId(0).map(messageID))!, toLang: (arguments.string(1))!, tone: arguments.string(2) ?? "neutral"))
        case .messagesTranslationAvailability: return bind(translationAvailability(peerId: arguments.peerId(0).map(peerID)))
        case .messagesUnread: return bind(unreadMessages(count: arguments.integer(0) ?? 30, cursor: arguments.messageCursor(1), folder: arguments.string(2).map(chatGroup), folderId: arguments.int32(3), includeMuted: arguments.bool(4) ?? true, visibility: visibility))
        case .messagesUnseenCounters: return bind(unseenCounters((arguments.peerId(0).map(peerID))!))
        case .messagesUnseenMentions: return bind(unseenCounterMessages(peerId: (arguments.peerId(0).map(peerID))!, kind: .mention, count: arguments.integer(1) ?? 30, cursor: arguments.messageCursor(2)))
        case .messagesUnseenReactions: return bind(unseenCounterMessages(peerId: (arguments.peerId(0).map(peerID))!, kind: .reaction, count: arguments.integer(1) ?? 30, cursor: arguments.messageCursor(2)))
        case .messagesUnseenReplies: return bind(unseenReplyMessages(peerId: (arguments.peerId(0).map(peerID))!, count: arguments.integer(1) ?? 30, cursor: arguments.messageCursor(2)))
        case .messagesWatch: return bind(engine.data.subscribe(TelegramEngine.EngineData.Item.Messages.Message(id: (arguments.messageId(0).map(messageID))!))) { value in projectOptional(value) { project($0) } }
        case .messagesWindow: return bind(messagePaginationWindow(peerId: (arguments.peerId(0).map(peerID))!, anchorId: arguments.messageId(1).map(messageID), count: arguments.integer(2) ?? 50, cursor: arguments.messageCursor(3), direction: arguments.string(4) ?? "around"))
        case .profileCollectibleUsername: return bind(collectibleUsernameInfo(username: (arguments.string(0))!))
        case .profileCommonChats: return bind(commonChats(peerId: (arguments.peerId(0).map(peerID))!, count: arguments.integer(1) ?? 50))
        case .profileDismissedSuggestions: return bind(engine.notices.getServerDismissedSuggestions()) { value in projectList(value) { project($0) } }
        case .profileFindChannel: return bind(engine.peers.findChannelById(channelId: (arguments.int64(0))!)) { value in projectOptional(value) { project($0) } }
        case .profileInfo: return bind(engine.loomReadPeerView((arguments.peerId(0).map(peerID))!)) { value in projectPeerInfo(value) }
        case .profileNotificationSounds: return bind(engine.peers.notificationSoundList()) { value in projectOptional(value) { project($0) } }
        case .profilePeer: return bind(engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: (arguments.peerId(0).map(peerID))!))) { value in projectOptional(value) { project($0) } }
        case .profilePhotos: return bind(engine.peers.requestPeerPhotos(peerId: (arguments.peerId(0).map(peerID))!)) { value in projectList(value) { project($0) } }
        case .profilePresence: return bind(engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Presence(id: (arguments.peerId(0).map(peerID))!))) { value in projectOptional(value, projectPresence) }
        case .profileResolveUsername: return bind(engine.peers.resolvePeerByName(name: (arguments.string(0))!, referrer: nil, ageLimit: arguments.int32(1) ?? 2 * 60 * 60 * 24), project)
        case .profileSavedMusicIds: return bind(engine.peers.savedMusicIds()) { value in projectOptional(value) { projectList($0.sorted(), project) } }
        case .profileSearchRemotePeers: return bind(engine.contacts.searchRemotePeers(query: (arguments.string(0))!, scope: .everywhere)) { value in .record(["local": projectList(value.0, project), "global": projectList(value.1, project)]) }
        case .profileSelf: return bind(engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: engine.account.peerId))) { value in projectOptional(value) { project($0) } }
        case .profileSimilarity: return bind(peerSimilarity(peerId: (arguments.peerId(0).map(peerID))!, count: arguments.integer(1) ?? 20, visibility: visibility))
        case .profileSupportId: return bind(engine.peers.supportPeerId()) { value in projectOptional(value) { project($0) } }
        case .profileTimeZones: return bind(engine.accountData.cachedTimeZoneList()) { value in projectOptional(value) { project($0) } }
        case .profileUsernameAvailability: return bind(engine.peers.addressNameAvailability(domain: .account, name: (arguments.string(0))!), project)
        case .profileUsernames: return bind(peerUsernames(peerId: (arguments.peerId(0).map(peerID))!))
        case .profileValidateUsername: return bind(engine.peers.validateAddressNameInteractive(domain: .account, name: (arguments.string(0))!), project)
        case .reactionsAvailable: return bind(engine.stickers.availableReactions()) { value in projectOptional(value) { project($0) } }
        case .reactionsMessageEffects: return bind(engine.stickers.availableMessageEffects()) { value in projectOptional(value) { project($0) } }
        case .reactionsSendAsChannels: return bind(engine.peers.channelsForPublicReaction(useLocalCache: (arguments.bool(0))!)) { value in projectList(value) { project($0) } }
        case .savedMessagesMessages: return bind(savedMessagesFiltered(tag: arguments.string(0), count: arguments.integer(1) ?? 30, cursor: arguments.messageCursor(2), visibility: visibility))
        case .savedMessagesTagCounts: return bind(engine.data.subscribe(TelegramEngine.EngineData.Item.Messages.SavedMessageTagStats(peerId: engine.account.peerId, threadId: nil))) { value in projectSavedTagStats(value) }
        case .savedMessagesTags: return bind(engine.stickers.savedMessageTags()) { value in projectSavedMessageTags(value.0, files: value.1) }
        case .searchChats: return bind(engine.contacts.searchLocalPeers(query: (arguments.string(0))!, scope: searchMessagesScope(arguments.string(1) ?? "everywhere"), predicate: nil)) { value in projectList(value) { project($0) } }
        case .searchCount: return bind(searchMessagesCountFiltered(query: (arguments.string(0))!, filter: arguments.string(1) ?? "all", peerId: arguments.peerId(2).map(peerID), fromPeerId: arguments.peerId(3).map(peerID), minDate: arguments.int32(4), maxDate: arguments.int32(5), scope: arguments.string(6) ?? "everywhere", folderId: arguments.int32(7))) { value in projectOptional(value, project) }
        case .searchGifs: return bind(searchGifsPaginated(query: (arguments.string(0))!, cursor: arguments.string(1)))
        case .searchHashtag: return bind(searchHashtagPaginated(hashtag: (arguments.string(0))!, peerId: arguments.peerId(1).map(peerID), count: arguments.int32(2) ?? 50, cursor: arguments.string(3), visibility: visibility))
        case .searchMessages: return bind(searchMessagesFiltered(query: (arguments.string(0))!, filter: arguments.string(1) ?? "all", peerId: arguments.peerId(2).map(peerID), fromPeerId: arguments.peerId(5).map(peerID), minDate: arguments.int32(6), maxDate: arguments.int32(7), scope: arguments.string(8) ?? "everywhere", folderId: arguments.int32(9), count: arguments.int32(3) ?? 50, cursor: arguments.string(4), visibility: visibility))
        case .searchRanked: return bind(rankedSearch(query: (arguments.string(0))!, peerIds: arguments.peerIds(1)?.map(peerID), filter: arguments.string(2) ?? "all", minDate: arguments.int32(3), maxDate: arguments.int32(4), count: arguments.integer(5) ?? 30, cursor: arguments.string(6), visibility: visibility))
        case .starsBalance: return bind(starsBalance())
        case .starsTransactions: return bind(starsTransactions(direction: arguments.string(0) ?? "all", cursor: arguments.string(1), count: arguments.integer(2) ?? 30, visibility: visibility))
        case .statsCanView: return bind(canViewStats((arguments.peerId(0).map(peerID))!))
        case .statsChannel: return bind(channelStats((arguments.peerId(0).map(peerID))!))
        case .statsGroup: return bind(groupStats((arguments.peerId(0).map(peerID))!))
        case .statsMessage: return bind(messageStats((arguments.messageId(0).map(messageID))!))
        case .stickersArchivedPacks: return bind(engine.stickers.archivedStickerPacks(namespace: arguments.string(0).map(archivedNamespace) ?? .stickers)) { value in projectList(value) { project($0) } }
        case .stickersCachedPack: return bind(engine.stickers.cachedStickerPack(reference: (arguments.string(0).map(StickerPackReference.name))!, forceRemote: (arguments.bool(1))!), project)
        case .stickersEmojiCategories: return bind(engine.stickers.emojiSearchCategories(kind: arguments.string(0).map(emojiCategoryKind) ?? .emoji)) { value in projectOptional(value, projectEmojiCategories) }
        case .stickersFeaturedPacks: return bind(featuredStickerPacks())
        case .stickersGreeting: return bind(engine.stickers.randomGreetingSticker()) { value in projectOptional(value) { project($0) } }
        case .stickersInlineFiles: return bind(engine.stickers.resolveInlineStickers(fileIds: (arguments.int64s(0))!)) { value in projectMap(value, key: { String($0) }, value: project) }
        case .stickersInstalledItems: return bind(engine.itemCollections.allItems(namespace: (arguments.string(0).map(packNamespace))!)) { value in projectList(value) { project($0) } }
        case .stickersIsGifSaved: return bind(isOrderedMediaSaved((arguments.mediaId(0).map(mediaID))!, listId: Namespaces.OrderedItemList.CloudRecentGifs), project)
        case .stickersIsSaved: return bind(isOrderedMediaSaved((arguments.mediaId(0).map(mediaID))!, listId: Namespaces.OrderedItemList.CloudSavedStickers), project)
        case .stickersLoadPack: return bind(engine.stickers.loadedStickerPack(reference: (arguments.string(0).map(StickerPackReference.name))!, forceActualized: (arguments.bool(1))!, ignoreCache: arguments.bool(2) ?? false), project)
        case .stickersLocalInlineFiles: return bind(engine.stickers.resolveInlineStickersLocal(fileIds: (arguments.int64s(0))!)) { value in projectMap(value, key: { String($0) }, value: project) }
        case .stickersMyPacks: return bind(engine.stickers.getMyStickerSets()) { value in .list(value.prefix(200).map { .record(["pack": project($0.0), "preview": projectOptional($0.1, project)]) }) }
        case .stickersPacks: return bind(engine.data.subscribe(TelegramEngine.EngineData.Item.ItemCollections.InstalledPackInfos(namespace: arguments.string(0).map(packNamespace) ?? Namespaces.ItemCollection.CloudStickerPacks))) { value in projectList(value.compactMap { $0.info as? StickerPackCollectionInfo }, project) }
        case .stickersPeerEmojiPack: return bind(engine.peers.peerSpecificEmojiPack(peerId: (arguments.peerId(0).map(peerID))!), project)
        case .stickersPeerPack: return bind(engine.peers.peerSpecificStickerPack(peerId: (arguments.peerId(0).map(peerID))!), project)
        case .stickersRecent: return bind(orderedMediaList(listId: Namespaces.OrderedItemList.CloudRecentStickers))
        case .stickersSaved: return bind(orderedMediaList(listId: Namespaces.OrderedItemList.CloudSavedStickers))
        case .stickersSavedGifs: return bind(orderedMediaList(listId: Namespaces.OrderedItemList.CloudRecentGifs))
        case .stickersSearch: return bind(engine.stickers.searchStickers(query: arguments.string(0), emoticon: (arguments.strings(1))!, inputLanguageCode: arguments.string(2) ?? "", scope: arguments.string(3).map(stickerScope) ?? [.installed, .remote])) { value in .record(["items": projectList(value.items, project), "isFinal": .bool(value.isFinalResult)]) }
        case .stickersSearchEmoji: return bind(engine.stickers.searchEmoji(query: arguments.string(0), emoticon: (arguments.strings(1))!, inputLanguageCode: arguments.string(2) ?? "")) { value in .record(["items": projectList(value.items, project), "isFinal": .bool(value.isFinalResult)]) }
        case .stickersSearchEmojiKeywords: return bind(engine.stickers.searchEmojiKeywords(inputLanguageCode: (arguments.string(0))!, query: (arguments.string(1))!, completeMatch: (arguments.bool(2))!)) { value in projectList(value) { project($0) } }
        case .stickersSearchEmojiPacks: return bind(liveSearchInstalledPacks(query: (arguments.string(0))!, namespace: Namespaces.ItemCollection.CloudEmojiPacks))
        case .stickersSearchPacks: return bind(liveSearchInstalledPacks(query: (arguments.string(0))!, namespace: Namespaces.ItemCollection.CloudStickerPacks))
        case .stickersSearchRemoteEmojiPacks: return bind(engine.stickers.searchEmojiSetsRemotely(query: (arguments.string(0))!), project)
        case .stickersSearchRemotePacks: return bind(engine.stickers.searchStickerSetsRemotely(query: (arguments.string(0))!), project)
        case .stickersSuggestPackName: return bind(engine.stickers.getStickerSetShortNameSuggestion(title: (arguments.string(0))!)) { value in projectOptional(value) { project($0) } }
        case .stickersValidatePackName: return bind(engine.stickers.validateStickerSetShortNameInteractive(shortName: (arguments.string(0))!), project)
        case .storiesAllUploadProgress: return bind(engine.messages.allStoriesUploadProgress()) { value in projectPeerMap(value, value: project) }
        case .storiesGet: return bind(engine.messages.getStory(peerId: (arguments.peerId(0).map(peerID))!, id: (arguments.int32(1))!)) { value in projectOptional(value) { project($0) } }
        case .storiesLink: return bind(engine.messages.exportStoryLink(peerId: (arguments.peerId(0).map(peerID))!, id: (arguments.int32(1))!)) { value in projectOptional(value) { project($0) } }
        case .storiesPeerActive: return bind(peerActiveStories((arguments.peerId(0).map(peerID))!))
        case .storiesPeerArchive: return bind(peerStoryList(peerId: (arguments.peerId(0).map(peerID))!, isArchived: true))
        case .storiesPeerPinned: return bind(peerStoryList(peerId: (arguments.peerId(0).map(peerID))!, isArchived: false))
        case .storiesPeerReady: return bind(engine.messages.peerStoriesAreReady(id: (arguments.peerId(0).map(peerID))!, minId: (arguments.int32(1))!), project)
        case .storiesPeerStats: return bind(engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.StoryStats(id: (arguments.peerId(0).map(peerID))!))) { value in projectOptional(value, projectStoryStats) }
        case .storiesPendingId:
            let value = engine.messages.lookUpPendingStoryIdMapping(peerId: (arguments.peerId(0).map(peerID))!, stableId: (arguments.int32(1))!)
            emit(projectOptional(value) { project($0) })
            complete()
            return {}
        case .storiesPendingUploads: return bind(engine.messages.pendingStoryUploads()) { value in projectMap(value, key: { String($0) }, value: project) }
        case .storiesSendAsChannels: return bind(engine.peers.channelsForStories()) { value in projectList(value) { project($0) } }
        case .storiesSendAsPeers: return bind(engine.peers.liveStorySendAsAvailablePeers(peerId: (arguments.peerId(0).map(peerID))!)) { value in projectList(value) { project($0) } }
        case .storiesSubscriptions: return bind(engine.messages.storySubscriptions(isHidden: (arguments.bool(0))!, tempKeepNewlyArchived: arguments.bool(1) ?? false), project)
        case .storiesUploadEvents: return bind(engine.messages.allStoriesUploadEvents()) { value in .record(["localId": project(value.0), "serverId": project(value.1)]) }
        case .storiesUploadProgress: return bind(engine.messages.storyUploadProgress(stableId: (arguments.int32(0))!), project)
        case .themesChatThemes: return bind(engine.themes.getChatThemes(accountManager: accountManager, forceUpdate: arguments.bool(0) ?? false, onlyCached: arguments.bool(1) ?? false)) { value in projectList(value) { project($0) } }
        case .themesList: return bind(engine.themes.themes(accountManager: accountManager, forceUpdate: arguments.bool(0) ?? false)) { value in projectList(value) { project($0) } }
        case .themesWallpapers: return bind(engine.themes.wallpapers(forceUpdate: arguments.bool(0) ?? false)) { value in projectList(value) { project($0) } }
        }
    }
}
