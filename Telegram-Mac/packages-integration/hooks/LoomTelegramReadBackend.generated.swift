import HiddenChats
import LoomCore
import LoomTelegramAPI
import Postbox
import SwiftSignalKit
import TelegramCore

extension LoomTelegramEngineReadBackend {
    func startEngine(_ source: TelegramReadSource, arguments: TelegramReadArguments, visibility: HiddenChatsVisibility,
               emit: @escaping (Value) -> Void, complete: @escaping () -> Void) -> () -> Void {
        switch source {
        case .analyticsMessageStats:
            return observe(messageAnalytics(peerId: (arguments.peerId(0).map(peerID))!, from: arguments.int32(1), to: arguments.int32(2), maxMessages: arguments.integer(3) ?? 2000, topWordsLimit: arguments.integer(4) ?? 20), once: true, emit: emit, complete: complete) { value in
                value
            }
        case .botsAttachMenu:
            return observe(engine.messages.attachMenuBots(), once: true, emit: emit, complete: complete) { value in
                projectList(value) { project($0) }
            }
        case .botsCanSendMessages:
            return observe(engine.messages.canBotSendMessages(botId: (arguments.peerId(0).map(peerID))!), once: true, emit: emit, complete: complete) { value in
                project(value)
            }
        case .botsCommands:
            return observe(engine.peers.peerCommands(id: (arguments.peerId(0).map(peerID))!), emit: emit, complete: complete) { value in
                project(value)
            }
        case .botsRecentApps:
            return observe(engine.peers.recentApps(), emit: emit, complete: complete) { value in
                projectList(value) { project($0) }
            }
        case .botsRecentInline:
            return observe(liveRecentInlineBots(), emit: emit, complete: complete) { value in
                value
            }
        case .botsRecommended:
            return observe(engine.peers.recommendedBots(peerId: (arguments.peerId(0).map(peerID))!), emit: emit, complete: complete) { value in
                projectOptional(value) { project($0) }
            }
        case .botsRecommendedAppIds:
            return observe(engine.peers.recommendedAppPeerIds(), emit: emit, complete: complete) { value in
                projectOptional(value) { projectList($0) { project($0) } }
            }
        case .botsUsernameAvailability:
            return observe(engine.peers.checkBotUsername((arguments.string(0))!), once: true, emit: emit, complete: complete) { value in
                project(value)
            }
        case .callsCachedDisplayPeers:
            return observe(engine.calls.cachedGroupCallDisplayAsAvailablePeers(peerId: (arguments.peerId(0).map(peerID))!), once: true, emit: emit, complete: complete) { value in
                projectList(value) { project($0) }
            }
        case .callsCurrent:
            return observe(liveCurrentGroupCall((arguments.peerId(0).map(peerID))!), emit: emit, complete: complete) { value in
                projectOptional(value) { project($0) }
            }
        case .callsHistory:
            return observe(callHistory(scope: arguments.string(0) ?? "all", count: arguments.integer(1) ?? 30, cursor: arguments.messageCursor(2), visibility: visibility), emit: emit, complete: complete) { value in
                value
            }
        case .callsServerTime:
            return observe(engine.calls.serverTime(), once: true, emit: emit, complete: complete) { value in
                project(value)
            }
        case .chatsAdministeredPublicChannels:
            return observe(engine.peers.adminedPublicChannels(scope: .all), once: true, emit: emit, complete: complete) { value in
                projectList(value) { project($0) }
            }
        case .chatsBoostStatus:
            return observe(engine.peers.getChannelBoostStatus(peerId: (arguments.peerId(0).map(peerID))!), once: true, emit: emit, complete: complete) { value in
                projectOptional(value) { project($0) }
            }
        case .chatsBoostsAndPremium:
            return observe(chatBoostsAndPremium(peerId: (arguments.peerId(0).map(peerID))!), emit: emit, complete: complete) { value in
                value
            }
        case .chatsCanCreatePublicChannel:
            return observe(engine.peers.checkPublicChannelCreationAvailability(location: arguments.bool(0) ?? false), once: true, emit: emit, complete: complete) { value in
                project(value)
            }
        case .chatsCommunities:
            return observe(liveCommunities(), emit: emit, complete: complete) { value in
                projectList(value) { project($0) }
            }
        case .chatsCommunitiesState:
            return observe(engine.peers.updatedCommunitiesState(), emit: emit, complete: complete) { value in
                projectCommunitiesState(value)
            }
        case .chatsDiscussionGroups:
            return observe(engine.peers.availableGroupsForChannelDiscussion(), once: true, emit: emit, complete: complete) { value in
                projectList(value) { project($0) }
            }
        case .chatsFiltered:
            return observe(filteredChatList(filter: arguments.string(0) ?? "all", folderId: arguments.int32(1), count: arguments.integer(2) ?? 30, cursor: arguments.chatCursor(3), visibility: visibility), emit: emit, complete: complete) { value in
                value
            }
        case .chatsFolderChats:
            return observe(filteredChatList(filter: "folder", folderId: (arguments.int32(0))!, count: arguments.integer(1) ?? 30, cursor: arguments.chatCursor(2), visibility: visibility), emit: emit, complete: complete) { value in
                value
            }
        case .chatsFolderStatus:
            return observe(engine.peers.updatedChatListFiltersInfo(), emit: emit, complete: complete) { value in
                .record(["folders": projectList(value.filters, project), "synced": .bool(value.synchronized)])
            }
        case .chatsFolderUpdates:
            return observe(engine.peers.subscribedChatFolderUpdates(folderId: (arguments.int32(0))!), emit: emit, complete: complete) { value in
                projectOptional(value) { project($0) }
            }
        case .chatsFolders:
            return observe(engine.peers.updatedChatListFilters(), emit: emit, complete: complete) { value in
                projectList(value) { project($0) }
            }
        case .chatsFoldersSynced:
            return observe(engine.peers.chatListFiltersAreSynced(), emit: emit, complete: complete) { value in
                project(value)
            }
        case .chatsInactiveChannels:
            return observe(engine.peers.inactiveChannelList(), once: true, emit: emit, complete: complete) { value in
                projectList(value) { project($0) }
            }
        case .chatsIsInCollapsedCommunity:
            return observe(liveIsHiddenByCollapsedCommunity((arguments.peerId(0).map(peerID))!), emit: emit, complete: complete) { value in
                project(value)
            }
        case .chatsLastMessages:
            return observe(lastMessages((arguments.peerId(0).map(peerID))!, count: arguments.integer(1) ?? 30), emit: emit, complete: complete) { value in
                projectList(value, project)
            }
        case .chatsLeaveFolderSuggestions:
            return observe(engine.peers.requestLeaveChatFolderSuggestions(folderId: (arguments.int32(0))!), once: true, emit: emit, complete: complete) { value in
                projectList(value) { project($0) }
            }
        case .chatsList:
            return observe(liveChatList(group: arguments.string(0).map(chatGroup) ?? .root, filterPredicate: nil, count: arguments.integer(1) ?? 30, cursor: arguments.chatCursor(2), visibility: visibility), emit: emit, complete: complete) { value in
                value
            }
        case .chatsLocalChannelIds:
            return observe(liveLocalChannelIds(), emit: emit, complete: complete) { value in
                projectList(value) { project($0) }
            }
        case .chatsMembers:
            return observe(peerMembers(peerId: (arguments.peerId(0).map(peerID))!, filter: arguments.string(1) ?? "recent", query: arguments.string(2), offset: TelegramReadOffsetCursor.offset(arguments.string(5)) ?? arguments.int32(3) ?? 0, count: arguments.int32(4) ?? 50), once: true, emit: emit, complete: complete) { value in
                value
            }
        case .chatsNextOwner:
            return observe(engine.peers.getFutureCreatorAfterLeave(peerId: (arguments.peerId(0).map(peerID))!), once: true, emit: emit, complete: complete) { value in
                projectOptional(value) { project($0) }
            }
        case .chatsOnlineCount:
            return observe(engine.peers.chatOnlineMembers(peerId: (arguments.peerId(0).map(peerID))!), once: true, emit: emit, complete: complete) { value in
                project(value)
            }
        case .chatsPeerUnread:
            return observe(peerUnread((arguments.peerId(0).map(peerID))!), emit: emit, complete: complete) { value in
                value
            }
        case .chatsPeers:
            return observe(engine.messages.chatListPeers(group: arguments.string(0).map(chatGroup) ?? .root, filterPredicate: nil, count: arguments.integer(1) ?? 30), emit: emit, complete: complete) { value in
                .record(["peers": peers(value.0), "hasEarlier": .bool(value.1)])
            }
        case .chatsPinnedIds:
            return observe(pinnedChatIds(group: arguments.string(0).map(chatGroup) ?? .root), emit: emit, complete: complete) { value in
                value
            }
        case .chatsPinnedTopics:
            return observe(livePinnedTopics((arguments.peerId(0).map(peerID))!), emit: emit, complete: complete) { value in
                projectList(value) { project($0) }
            }
        case .chatsRecentPeers:
            return observe(engine.peers.recentPeers(), emit: emit, complete: complete) { value in
                project(value)
            }
        case .chatsRecentSearches:
            return observe(engine.peers.recentlySearchedPeers(), emit: emit, complete: complete) { value in
                projectList(value) { project($0) }
            }
        case .chatsRecommendedChannelIds:
            return observe(engine.peers.recommendedChannelPeerIds(peerId: arguments.peerId(0).map(peerID)), emit: emit, complete: complete) { value in
                projectOptional(value) { projectList($0) { project($0) } }
            }
        case .chatsRecommendedChannels:
            return observe(engine.peers.recommendedChannels(peerId: arguments.peerId(0).map(peerID)), emit: emit, complete: complete) { value in
                projectOptional(value) { project($0) }
            }
        case .chatsRequiresPremium:
            return observe(engine.peers.subscribeIsPremiumRequiredForMessaging(id: (arguments.peerId(0).map(peerID))!), emit: emit, complete: complete) { value in
                project(value)
            }
        case .chatsSearchForumTopics:
            return observe(engine.messages.searchForumTopics(peerId: (arguments.peerId(0).map(peerID))!, query: arguments.string(1), iconEmojiId: arguments.int64(2)), once: true, emit: emit, complete: complete) { value in
                projectList(value) { project($0) }
            }
        case .chatsSearchLocalPeers:
            return observe(engine.contacts.searchLocalPeers(query: (arguments.string(0))!, scope: .everywhere, predicate: nil), once: true, emit: emit, complete: complete) { value in
                projectList(value) { project($0) }
            }
        case .chatsSearchMembers:
            return observe(engine.peers.searchGroupMembers(peerId: (arguments.peerId(0).map(peerID))!, query: (arguments.string(1))!), emit: emit, complete: complete) { value in
                projectList(value) { project($0) }
            }
        case .chatsSendAsPeers:
            return observe(engine.peers.sendAsAvailablePeers(peerId: (arguments.peerId(0).map(peerID))!), once: true, emit: emit, complete: complete) { value in
                projectList(value) { project($0) }
            }
        case .chatsSuggestions:
            return observe(engine.notices.getPeerSpecificServerProvidedSuggestions(peerId: (arguments.peerId(0).map(peerID))!), emit: emit, complete: complete) { value in
                projectList(value) { project($0) }
            }
        case .chatsThreads:
            return observe(engine.messages.peerThreads(peerId: (arguments.peerId(0).map(peerID))!, isMonoforum: arguments.bool(1) ?? false), emit: emit, complete: complete) { value in
                projectPeerThreads(value)
            }
        case .chatsUnreadPeerIds:
            return observe(liveUnreadPeerIds(group: arguments.string(0).map(chatGroup) ?? .root), emit: emit, complete: complete) { value in
                projectList(value) { project($0) }
            }
        case .chatsUnreadSummary:
            return observe(unreadSummary(), emit: emit, complete: complete) { value in
                value
            }
        case .chatsUsernameAssignment:
            return observe(engine.peers.channelAddressNameAssignmentAvailability(peerId: arguments.peerId(0).map(peerID)), once: true, emit: emit, complete: complete) { value in
                project(value)
            }
        case .chatsWatchFolders:
            return observe(engine.peers.updatedChatListFilters(), emit: emit, complete: complete) { value in
                projectList(value) { project($0) }
            }
        case .contactsCloseFriends:
            return observe(engine.data.subscribe(TelegramEngine.EngineData.Item.Contacts.CloseFriends()), emit: emit, complete: complete) { value in
                projectList(value) { project($0) }
            }
        case .contactsList:
            return observe(engine.data.subscribe(TelegramEngine.EngineData.Item.Contacts.List(includePresences: false)), emit: emit, complete: complete) { value in
                peers(value.peers)
            }
        case .contactsPage:
            return observe(contactsPage(count: arguments.integer(0) ?? 50, cursor: arguments.string(1), withPresence: arguments.bool(2) ?? false), emit: emit, complete: complete) { value in
                value
            }
        case .contactsSearch:
            return observe(engine.contacts.searchContacts(query: (arguments.string(0))!), once: true, emit: emit, complete: complete) { value in
                peers(value.0)
            }
        case .contactsTopIds:
            return observe(engine.data.subscribe(TelegramEngine.EngineData.Item.Contacts.Top()), emit: emit, complete: complete) { value in
                projectList(value) { project($0) }
            }
        case .contactsWithPresence:
            return observe(engine.data.subscribe(TelegramEngine.EngineData.Item.Contacts.List(includePresences: true)), emit: emit, complete: complete) { value in
                projectContactsWithPresence(value)
            }
        case .eventsOnCall:
            return observe(eventStream(kind: .call, scope: arguments.string(0) ?? "all", visibility: visibility), emit: emit, complete: complete) { value in
                value
            }
        case .eventsOnChatListChange:
            return observe(eventStream(kind: .chatListChange, folder: arguments.string(0).map(chatGroup), visibility: visibility), emit: emit, complete: complete) { value in
                value
            }
        case .eventsOnDelete:
            return observe(eventStream(kind: .delete, peerId: arguments.peerId(0).map(peerID), visibility: visibility), emit: emit, complete: complete) { value in
                value
            }
        case .eventsOnEdit:
            return observe(eventStream(kind: .edit, peerId: arguments.peerId(0).map(peerID), visibility: visibility), emit: emit, complete: complete) { value in
                value
            }
        case .eventsOnNewMessage:
            return observe(eventStream(kind: .newMessage, filter: arguments.string(0) ?? "all", peerId: arguments.peerId(1).map(peerID), incomingOnly: arguments.bool(2) ?? false, hasMedia: arguments.bool(3), query: arguments.string(4), minLength: arguments.integer(5), visibility: visibility), emit: emit, complete: complete) { value in
                value
            }
        case .eventsOnReaction:
            return observe(eventStream(kind: .reaction, peerId: arguments.peerId(0).map(peerID), messageId: arguments.messageId(1).map(messageID), visibility: visibility), emit: emit, complete: complete) { value in
                value
            }
        case .eventsOnReadState:
            return observe(eventStream(kind: .readState, peerId: arguments.peerId(0).map(peerID), visibility: visibility), emit: emit, complete: complete) { value in
                value
            }
        case .eventsOnStoryPosted:
            return observe(eventStream(kind: .storyPosted, peerId: arguments.peerId(0).map(peerID), visibility: visibility), emit: emit, complete: complete) { value in
                value
            }
        case .eventsOnTyping:
            return observe(eventStream(kind: .typing, peerId: arguments.peerId(0).map(peerID), visibility: visibility), emit: emit, complete: complete) { value in
                value
            }
        case .feedInterests:
            return observe(engine.feed.interestCategories(), once: true, emit: emit, complete: complete) { value in
                projectOptional(value) { project($0) }
            }
        case .feedSearch:
            return observe(engine.feed.searchForYouPosts(query: (arguments.string(0))!, limit: (arguments.int32(1))!), once: true, emit: emit, complete: complete) { value in
                projectOptional(value) { projectList($0) { project($0) } }
            }
        case .giftsCachedCollectible:
            return observe(engine.payments.cachedUniqueStarGift(slug: (arguments.string(0))!), once: true, emit: emit, complete: complete) { value in
                projectOptional(value) { project($0) }
            }
        case .giftsCatalog:
            return observe(engine.payments.cachedStarGifts(), emit: emit, complete: complete) { value in
                projectOptional(value) { projectList($0) { project($0) } }
            }
        case .giftsCollectible:
            return observe(engine.payments.getUniqueStarGift(slug: (arguments.string(0))!), once: true, emit: emit, complete: complete) { value in
                project(value)
            }
        case .giftsPeer:
            return observe(peerProfileGifts(peerId: (arguments.peerId(0).map(peerID))!, filter: arguments.string(1) ?? "all", sort: arguments.string(2) ?? "date", count: arguments.int32(3) ?? 36), emit: emit, complete: complete) { value in
                value
            }
        case .giftsPeerCount:
            return observe(peerGiftCount((arguments.peerId(0).map(peerID))!), emit: emit, complete: complete) { value in
                projectOptional(value, project)
            }
        case .giftsUpgradeAttributes:
            return observe(engine.payments.getStarGiftUpgradeAttributes(giftId: (arguments.int64(0))!), once: true, emit: emit, complete: complete) { value in
                projectOptional(value) { projectList($0) { project($0) } }
            }
        case .localizationCountries:
            return observe(engine.localization.getCountriesList(accountManager: accountManager, langCode: arguments.string(0), forceUpdate: arguments.bool(1) ?? false), once: true, emit: emit, complete: complete) { value in
                projectList(value) { project($0) }
            }
        case .localizationDeepLinkInfo:
            return observe(engine.resolve.getDeepLinkInfo(path: (arguments.string(0))!), once: true, emit: emit, complete: complete) { value in
                projectOptional(value) { project($0) }
            }
        case .localizationPreview:
            return observe(engine.localization.requestLocalizationPreview(identifier: (arguments.string(0))!), once: true, emit: emit, complete: complete) { value in
                project(value)
            }
        case .localizationSuggestion:
            return observe(engine.localization.suggestedLocalizationInfo(languageCode: (arguments.string(0))!, extractKeys: (arguments.strings(1))!), once: true, emit: emit, complete: complete) { value in
                project(value)
            }
        case .messagesActiveLiveLocations:
            return observe(engine.messages.activeLiveLocationMessages(), emit: emit, complete: complete) { value in
                projectList(value) { project($0) }
            }
        case .messagesAround:
            return observe(messagesAround(peerId: (arguments.peerId(0).map(peerID))!, messageId: (arguments.messageId(1).map(messageID))!, count: arguments.integer(2) ?? 30), emit: emit, complete: complete) { value in
                value
            }
        case .messagesAuthor:
            return observe(engine.messages.requestMessageAuthor(id: (arguments.messageId(0).map(messageID))!), once: true, emit: emit, complete: complete) { value in
                projectOptional(value) { project($0) }
            }
        case .messagesByLink:
            return observe(messageByLink((arguments.messageLink(0))!, visibility: visibility), once: true, emit: emit, complete: complete) { value in
                value
            }
        case .messagesContext:
            return observe(messageContextWindow(peerId: (arguments.peerId(0).map(peerID))!, messageId: (arguments.messageId(1).map(messageID))!, before: arguments.integer(2) ?? 10, after: arguments.integer(3) ?? 10), emit: emit, complete: complete) { value in
                value
            }
        case .messagesDownload:
            return observe(engine.messages.downloadMessage(messageId: (arguments.messageId(0).map(messageID))!), once: true, emit: emit, complete: complete) { value in
                projectOptional(value) { project($0) }
            }
        case .messagesFailedGroup:
            return observe(engine.messages.failedMessageGroup(id: (arguments.messageId(0).map(messageID))!), once: true, emit: emit, complete: complete) { value in
                projectList(value) { project($0) }
            }
        case .messagesFindAtTime:
            return observe(engine.messages.searchMessageIdByTimestamp(peerId: (arguments.peerId(0).map(peerID))!, threadId: arguments.int64(1), timestamp: (arguments.int32(2))!), once: true, emit: emit, complete: complete) { value in
                projectOptional(value) { project($0) }
            }
        case .messagesForDay:
            return observe(messagesForDay(peerId: (arguments.peerId(0).map(peerID))!, date: (arguments.dayDate(1))!, tzOffset: arguments.int32(2) ?? 0, count: arguments.integer(3) ?? 50, cursor: arguments.messageCursor(4)), emit: emit, complete: complete) { value in
                value
            }
        case .messagesGet:
            return observe(engine.data.get(TelegramEngine.EngineData.Item.Messages.Message(id: (arguments.messageId(0).map(messageID))!)), once: true, emit: emit, complete: complete) { value in
                projectOptional(value) { project($0) }
            }
        case .messagesGroup:
            return observe(engine.data.subscribe(TelegramEngine.EngineData.Item.Messages.MessageGroup(id: (arguments.messageId(0).map(messageID))!)), emit: emit, complete: complete) { value in
                projectList(value) { project($0) }
            }
        case .messagesHasSavedPeers:
            return observe(engine.messages.savedMessagesHasPeersOtherThanSaved(), emit: emit, complete: complete) { value in
                project(value)
            }
        case .messagesHistory:
            return observe(historyMessages(peerId: (arguments.peerId(0).map(peerID))!, count: arguments.integer(1) ?? 30, cursor: arguments.messageCursor(2)), emit: emit, complete: complete) { value in
                value
            }
        case .messagesInRange:
            return observe(messagesInRange(peerId: (arguments.peerId(0).map(peerID))!, from: (arguments.int32(1))!, to: (arguments.int32(2))!, count: arguments.integer(3) ?? 50, cursor: arguments.messageCursor(4)), emit: emit, complete: complete) { value in
                value
            }
        case .messagesLink:
            return observe(engine.messages.exportMessageLink(peerId: (arguments.peerId(0).map(peerID))!, messageId: (arguments.messageId(1).map(messageID))!, isThread: arguments.bool(2) ?? false), once: true, emit: emit, complete: complete) { value in
                projectOptional(value) { project($0) }
            }
        case .messagesLinkPreviews:
            return observe(messageLinkPreviews(peerId: (arguments.peerId(0).map(peerID))!, messageId: arguments.messageId(1).map(messageID), count: arguments.integer(2) ?? 30, cursor: arguments.messageCursor(3)), emit: emit, complete: complete) { value in
                value
            }
        case .messagesLoad:
            return observe(engine.messages.getMessagesLoadIfNecessary((arguments.messageIds(0)?.map(messageID))!, strategy: .cloud(skipLocal: false)), emit: emit, complete: complete) { value in
                project(value)
            }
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
        case .messagesMedia:
            return observe(mediaMessages(peerId: (arguments.peerId(0).map(peerID))!, filter: arguments.string(1) ?? "media", count: arguments.integer(2) ?? 50, cursor: arguments.messageCursor(3)), emit: emit, complete: complete) { value in
                value
            }
        case .messagesMediaCounts:
            return observe(mediaCounts((arguments.peerId(0).map(peerID))!), emit: emit, complete: complete) { value in
                value
            }
        case .messagesPeerLiveLocations:
            return observe(engine.messages.topPeerActiveLiveLocationMessages(peerId: (arguments.peerId(0).map(peerID))!), emit: emit, complete: complete) { value in
                .record(["peer": projectOptional(value.0, project), "messages": projectList(value.1, project)])
            }
        case .messagesPinned:
            return observe(taggedMessages(peerId: (arguments.peerId(0).map(peerID))!, tag: .pinned, count: arguments.integer(1) ?? 50, cursor: arguments.messageCursor(2)), emit: emit, complete: complete) { value in
                value
            }
        case .messagesQuickReplies:
            return observe(engine.accountData.shortcutMessageList(onlyRemote: arguments.bool(0) ?? false), emit: emit, complete: complete) { value in
                project(value)
            }
        case .messagesReactors:
            return observe(messageReactors(messageId: (arguments.messageId(0).map(messageID))!, reaction: arguments.string(1), count: arguments.integer(2) ?? 50, cursor: arguments.string(3)), once: true, emit: emit, complete: complete) { value in
                value
            }
        case .messagesReadReceipts:
            return observe(messageReadReceipts(messageId: (arguments.messageId(0).map(messageID))!), once: true, emit: emit, complete: complete) { value in
                value
            }
        case .messagesReadStats:
            return observe(engine.messages.messageReadStats(id: (arguments.messageId(0).map(messageID))!), once: true, emit: emit, complete: complete) { value in
                projectOptional(value) { project($0) }
            }
        case .messagesRecent:
            return observe(recentTextMessages(count: arguments.integer(0) ?? 40, visibility: visibility), emit: emit, complete: complete) { value in
                value
            }
        case .messagesRecentHashtags:
            return observe(engine.messages.recentlyUsedHashtags(), emit: emit, complete: complete) { value in
                projectList(value) { project($0) }
            }
        case .messagesRemotelyDeleted:
            let value = engine.messages.synchronouslyIsMessageDeletedRemotely(ids: (arguments.messageIds(0)?.map(messageID))!)
            emit(projectList(value) { project($0) })
            complete()
            return {}
        case .messagesResolveLink:
            return observe(engine.peers.resolveMessageLink(slug: (arguments.string(0))!), once: true, emit: emit, complete: complete) { value in
                projectOptional(value) { project($0) }
            }
        case .messagesSavedPeerHead:
            return observe(engine.messages.savedMessagesPeerListHead(), emit: emit, complete: complete) { value in
                projectOptional(value) { project($0) }
            }
        case .messagesSavedPeersCount:
            return observe(engine.messages.savedMessagesPeersStats(), emit: emit, complete: complete) { value in
                projectOptional(value) { project($0) }
            }
        case .messagesSearch:
            return observe(legacySearchMessages(location: searchLocation(arguments.peerId(0)), query: (arguments.string(1))!, count: arguments.int32(2) ?? 50, visibility: visibility), once: true, emit: emit, complete: complete) { value in
                value
            }
        case .messagesSearchCount:
            return observe(engine.messages.getSearchMessageCount(location: searchLocation(arguments.peerId(0)), query: (arguments.string(1))!), once: true, emit: emit, complete: complete) { value in
                projectOptional(value) { project($0) }
            }
        case .messagesSearchHashtag:
            return observe(engine.messages.searchHashtagPosts(hashtag: (arguments.string(0))!, state: nil, limit: arguments.int32(1) ?? 50), once: true, emit: emit, complete: complete) { value in
                project(value.0)
            }
        case .messagesStyleExample:
            return observe(engine.messages.getAIComposeToneExample(slug: (arguments.string(0))!, num: (arguments.int32(1))!), once: true, emit: emit, complete: complete) { value in
                projectOptional(value) { project($0) }
            }
        case .messagesSummarize:
            return observe(summarizeMessage(messageId: (arguments.messageId(0).map(messageID))!, toLang: arguments.string(1)), once: true, emit: emit, complete: complete) { value in
                value
            }
        case .messagesSummary:
            return observe(messageSummary((arguments.messageId(0).map(messageID))!), emit: emit, complete: complete) { value in
                value
            }
        case .messagesThread:
            return observe(threadMessages(peerId: (arguments.peerId(0).map(peerID))!, threadId: (arguments.int64(1))!, count: arguments.integer(2) ?? 30, cursor: arguments.messageCursor(3), visibility: visibility), emit: emit, complete: complete) { value in
                value
            }
        case .messagesThreadInfo:
            return observe(threadInfo(peerId: (arguments.peerId(0).map(peerID))!, threadId: (arguments.int64(1))!, visibility: visibility), emit: emit, complete: complete) { value in
                value
            }
        case .messagesThreadTree:
            return observe(messageThreadTree(peerId: (arguments.peerId(0).map(peerID))!, rootMessageId: (arguments.messageId(1).map(messageID))!, maxDepth: arguments.integer(2) ?? 4, maxNodes: arguments.integer(3) ?? 100), emit: emit, complete: complete) { value in
                value
            }
        case .messagesTop:
            return observe(engine.data.subscribe(TelegramEngine.EngineData.Item.Messages.TopMessage(id: (arguments.peerId(0).map(peerID))!)), emit: emit, complete: complete) { value in
                projectOptional(value) { project($0) }
            }
        case .messagesTranscriptionLanguages:
            return observe(engine.messages.getTranscriptionLanguages(peerId: arguments.peerId(0).map(peerID)), once: true, emit: emit, complete: complete) { value in
                projectList(value) { project($0) }
            }
        case .messagesTranslate:
            return observe(translateMessage(messageId: (arguments.messageId(0).map(messageID))!, toLang: (arguments.string(1))!, tone: arguments.string(2) ?? "neutral"), once: true, emit: emit, complete: complete) { value in
                value
            }
        case .messagesTranslationAvailability:
            return observe(translationAvailability(peerId: arguments.peerId(0).map(peerID)), emit: emit, complete: complete) { value in
                value
            }
        case .messagesUnread:
            return observe(unreadMessages(count: arguments.integer(0) ?? 30, cursor: arguments.messageCursor(1), folder: arguments.string(2).map(chatGroup), folderId: arguments.int32(3), includeMuted: arguments.bool(4) ?? true, visibility: visibility), emit: emit, complete: complete) { value in
                value
            }
        case .messagesUnseenCounters:
            return observe(unseenCounters((arguments.peerId(0).map(peerID))!), emit: emit, complete: complete) { value in
                value
            }
        case .messagesUnseenMentions:
            return observe(unseenCounterMessages(peerId: (arguments.peerId(0).map(peerID))!, kind: .mention, count: arguments.integer(1) ?? 30, cursor: arguments.messageCursor(2)), emit: emit, complete: complete) { value in
                value
            }
        case .messagesUnseenReactions:
            return observe(unseenCounterMessages(peerId: (arguments.peerId(0).map(peerID))!, kind: .reaction, count: arguments.integer(1) ?? 30, cursor: arguments.messageCursor(2)), emit: emit, complete: complete) { value in
                value
            }
        case .messagesUnseenReplies:
            return observe(unseenReplyMessages(peerId: (arguments.peerId(0).map(peerID))!, count: arguments.integer(1) ?? 30, cursor: arguments.messageCursor(2)), emit: emit, complete: complete) { value in
                value
            }
        case .messagesWatch:
            return observe(engine.data.subscribe(TelegramEngine.EngineData.Item.Messages.Message(id: (arguments.messageId(0).map(messageID))!)), emit: emit, complete: complete) { value in
                projectOptional(value) { project($0) }
            }
        case .messagesWindow:
            return observe(messagePaginationWindow(peerId: (arguments.peerId(0).map(peerID))!, anchorId: arguments.messageId(1).map(messageID), count: arguments.integer(2) ?? 50, cursor: arguments.messageCursor(3), direction: arguments.string(4) ?? "around"), emit: emit, complete: complete) { value in
                value
            }
        case .profileCollectibleUsername:
            return observe(collectibleUsernameInfo(username: (arguments.string(0))!), once: true, emit: emit, complete: complete) { value in
                value
            }
        case .profileCommonChats:
            return observe(commonChats(peerId: (arguments.peerId(0).map(peerID))!, count: arguments.integer(1) ?? 50), emit: emit, complete: complete) { value in
                value
            }
        case .profileDismissedSuggestions:
            return observe(engine.notices.getServerDismissedSuggestions(), emit: emit, complete: complete) { value in
                projectList(value) { project($0) }
            }
        case .profileFindChannel:
            return observe(engine.peers.findChannelById(channelId: (arguments.int64(0))!), once: true, emit: emit, complete: complete) { value in
                projectOptional(value) { project($0) }
            }
        case .profileInfo:
            return observe(peerInfo((arguments.peerId(0).map(peerID))!), emit: emit, complete: complete) { value in
                value
            }
        case .profileNotificationSounds:
            return observe(engine.peers.notificationSoundList(), emit: emit, complete: complete) { value in
                projectOptional(value) { project($0) }
            }
        case .profilePeer:
            return observe(engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: (arguments.peerId(0).map(peerID))!)), emit: emit, complete: complete) { value in
                projectOptional(value) { project($0) }
            }
        case .profilePhotos:
            return observe(engine.peers.requestPeerPhotos(peerId: (arguments.peerId(0).map(peerID))!), once: true, emit: emit, complete: complete) { value in
                projectList(value) { project($0) }
            }
        case .profilePresence:
            return observe(engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Presence(id: (arguments.peerId(0).map(peerID))!)), emit: emit, complete: complete) { value in
                projectOptional(value, projectPresence)
            }
        case .profileResolveUsername:
            return observe(engine.peers.resolvePeerByName(name: (arguments.string(0))!, referrer: nil, ageLimit: arguments.int32(1) ?? 2 * 60 * 60 * 24), emit: emit, complete: complete) { value in
                project(value)
            }
        case .profileSavedMusicIds:
            return observe(engine.peers.savedMusicIds(), emit: emit, complete: complete) { value in
                projectOptional(value) { projectList($0.sorted(), project) }
            }
        case .profileSearchRemotePeers:
            return observe(engine.contacts.searchRemotePeers(query: (arguments.string(0))!, scope: .everywhere), once: true, emit: emit, complete: complete) { value in
                .record(["local": projectList(value.0, project), "global": projectList(value.1, project)])
            }
        case .profileSelf:
            return observe(engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: engine.account.peerId)), emit: emit, complete: complete) { value in
                projectOptional(value) { project($0) }
            }
        case .profileSimilarity:
            return observe(peerSimilarity(peerId: (arguments.peerId(0).map(peerID))!, count: arguments.integer(1) ?? 20, visibility: visibility), once: true, emit: emit, complete: complete) { value in
                value
            }
        case .profileSupportId:
            return observe(engine.peers.supportPeerId(), once: true, emit: emit, complete: complete) { value in
                projectOptional(value) { project($0) }
            }
        case .profileTimeZones:
            return observe(engine.accountData.cachedTimeZoneList(), emit: emit, complete: complete) { value in
                projectOptional(value) { project($0) }
            }
        case .profileUsernameAvailability:
            return observe(engine.peers.addressNameAvailability(domain: .account, name: (arguments.string(0))!), once: true, emit: emit, complete: complete) { value in
                project(value)
            }
        case .profileUsernames:
            return observe(peerUsernames(peerId: (arguments.peerId(0).map(peerID))!), emit: emit, complete: complete) { value in
                value
            }
        case .profileValidateUsername:
            return observe(engine.peers.validateAddressNameInteractive(domain: .account, name: (arguments.string(0))!), emit: emit, complete: complete) { value in
                project(value)
            }
        case .reactionsAvailable:
            return observe(engine.stickers.availableReactions(), emit: emit, complete: complete) { value in
                projectOptional(value) { project($0) }
            }
        case .reactionsMessageEffects:
            return observe(engine.stickers.availableMessageEffects(), emit: emit, complete: complete) { value in
                projectOptional(value) { project($0) }
            }
        case .reactionsSendAsChannels:
            return observe(engine.peers.channelsForPublicReaction(useLocalCache: (arguments.bool(0))!), once: true, emit: emit, complete: complete) { value in
                projectList(value) { project($0) }
            }
        case .savedMessagesMessages:
            return observe(savedMessagesFiltered(tag: arguments.string(0), count: arguments.integer(1) ?? 30, cursor: arguments.messageCursor(2), visibility: visibility), emit: emit, complete: complete) { value in
                value
            }
        case .savedMessagesTagCounts:
            return observe(engine.data.subscribe(TelegramEngine.EngineData.Item.Messages.SavedMessageTagStats(peerId: engine.account.peerId, threadId: nil)), emit: emit, complete: complete) { value in
                projectSavedTagStats(value)
            }
        case .savedMessagesTags:
            return observe(engine.stickers.savedMessageTags(), emit: emit, complete: complete) { value in
                projectSavedMessageTags(value.0, files: value.1)
            }
        case .searchChats:
            return observe(searchLocalChats(query: (arguments.string(0))!, scope: arguments.string(1) ?? "everywhere"), once: true, emit: emit, complete: complete) { value in
                projectList(value) { project($0) }
            }
        case .searchCount:
            return observe(searchMessagesCountFiltered(query: (arguments.string(0))!, filter: arguments.string(1) ?? "all", peerId: arguments.peerId(2).map(peerID), fromPeerId: arguments.peerId(3).map(peerID), minDate: arguments.int32(4), maxDate: arguments.int32(5), scope: arguments.string(6) ?? "everywhere", folderId: arguments.int32(7)), once: true, emit: emit, complete: complete) { value in
                projectOptional(value, project)
            }
        case .searchGifs:
            return observe(searchGifsPaginated(query: (arguments.string(0))!, cursor: arguments.string(1)), once: true, emit: emit, complete: complete) { value in
                value
            }
        case .searchHashtag:
            return observe(searchHashtagPaginated(hashtag: (arguments.string(0))!, peerId: arguments.peerId(1).map(peerID), count: arguments.int32(2) ?? 50, cursor: arguments.string(3), visibility: visibility), once: true, emit: emit, complete: complete) { value in
                value
            }
        case .searchMessages:
            return observe(searchMessagesFiltered(query: (arguments.string(0))!, filter: arguments.string(1) ?? "all", peerId: arguments.peerId(2).map(peerID), fromPeerId: arguments.peerId(5).map(peerID), minDate: arguments.int32(6), maxDate: arguments.int32(7), scope: arguments.string(8) ?? "everywhere", folderId: arguments.int32(9), count: arguments.int32(3) ?? 50, cursor: arguments.string(4), visibility: visibility), once: true, emit: emit, complete: complete) { value in
                value
            }
        case .searchRanked:
            return observe(rankedSearch(query: (arguments.string(0))!, peerIds: arguments.peerIds(1)?.map(peerID), filter: arguments.string(2) ?? "all", minDate: arguments.int32(3), maxDate: arguments.int32(4), count: arguments.integer(5) ?? 30, cursor: arguments.string(6), visibility: visibility), once: true, emit: emit, complete: complete) { value in
                value
            }
        case .starsBalance:
            return observe(starsBalance(), emit: emit, complete: complete) { value in
                value
            }
        case .starsTransactions:
            return observe(starsTransactions(direction: arguments.string(0) ?? "all", cursor: arguments.string(1), count: arguments.integer(2) ?? 30, visibility: visibility), once: true, emit: emit, complete: complete) { value in
                value
            }
        case .statsCanView:
            return observe(canViewStats((arguments.peerId(0).map(peerID))!), emit: emit, complete: complete) { value in
                value
            }
        case .statsChannel:
            return observe(channelStats((arguments.peerId(0).map(peerID))!), emit: emit, complete: complete) { value in
                value
            }
        case .statsGroup:
            return observe(groupStats((arguments.peerId(0).map(peerID))!), emit: emit, complete: complete) { value in
                value
            }
        case .statsMessage:
            return observe(messageStats((arguments.messageId(0).map(messageID))!), emit: emit, complete: complete) { value in
                value
            }
        case .stickersArchivedPacks:
            return observe(engine.stickers.archivedStickerPacks(namespace: arguments.string(0).map(archivedNamespace) ?? .stickers), once: true, emit: emit, complete: complete) { value in
                projectList(value) { project($0) }
            }
        case .stickersCachedPack:
            return observe(engine.stickers.cachedStickerPack(reference: (arguments.string(0).map(StickerPackReference.name))!, forceRemote: (arguments.bool(1))!), emit: emit, complete: complete) { value in
                project(value)
            }
        case .stickersEmojiCategories:
            return observe(engine.stickers.emojiSearchCategories(kind: arguments.string(0).map(emojiCategoryKind) ?? .emoji), emit: emit, complete: complete) { value in
                projectOptional(value, projectEmojiCategories)
            }
        case .stickersFeaturedPacks:
            return observe(featuredStickerPacks(), emit: emit, complete: complete) { value in
                value
            }
        case .stickersGreeting:
            return observe(engine.stickers.randomGreetingSticker(), once: true, emit: emit, complete: complete) { value in
                projectOptional(value) { project($0) }
            }
        case .stickersInlineFiles:
            return observe(engine.stickers.resolveInlineStickers(fileIds: (arguments.int64s(0))!), once: true, emit: emit, complete: complete) { value in
                projectMap(value, key: { String($0) }, value: project)
            }
        case .stickersInstalledItems:
            return observe(engine.itemCollections.allItems(namespace: (arguments.string(0).map(packNamespace))!), emit: emit, complete: complete) { value in
                projectList(value) { project($0) }
            }
        case .stickersIsGifSaved:
            return observe(isOrderedMediaSaved((arguments.mediaId(0).map(mediaID))!, listId: Namespaces.OrderedItemList.CloudRecentGifs), emit: emit, complete: complete) { value in
                project(value)
            }
        case .stickersIsSaved:
            return observe(isOrderedMediaSaved((arguments.mediaId(0).map(mediaID))!, listId: Namespaces.OrderedItemList.CloudSavedStickers), emit: emit, complete: complete) { value in
                project(value)
            }
        case .stickersLoadPack:
            return observe(engine.stickers.loadedStickerPack(reference: (arguments.string(0).map(StickerPackReference.name))!, forceActualized: (arguments.bool(1))!, ignoreCache: arguments.bool(2) ?? false), emit: emit, complete: complete) { value in
                project(value)
            }
        case .stickersLocalInlineFiles:
            return observe(engine.stickers.resolveInlineStickersLocal(fileIds: (arguments.int64s(0))!), once: true, emit: emit, complete: complete) { value in
                projectMap(value, key: { String($0) }, value: project)
            }
        case .stickersMyPacks:
            return observe(engine.stickers.getMyStickerSets(), once: true, emit: emit, complete: complete) { value in
                .list(value.prefix(200).map { .record(["pack": project($0.0), "preview": projectOptional($0.1, project)]) })
            }
        case .stickersPacks:
            return observe(engine.data.subscribe(TelegramEngine.EngineData.Item.ItemCollections.InstalledPackInfos(namespace: arguments.string(0).map(packNamespace) ?? Namespaces.ItemCollection.CloudStickerPacks)), emit: emit, complete: complete) { value in
                projectList(value.compactMap { $0.info as? StickerPackCollectionInfo }, project)
            }
        case .stickersPeerEmojiPack:
            return observe(engine.peers.peerSpecificEmojiPack(peerId: (arguments.peerId(0).map(peerID))!), emit: emit, complete: complete) { value in
                project(value)
            }
        case .stickersPeerPack:
            return observe(engine.peers.peerSpecificStickerPack(peerId: (arguments.peerId(0).map(peerID))!), emit: emit, complete: complete) { value in
                project(value)
            }
        case .stickersRecent:
            return observe(orderedMediaList(listId: Namespaces.OrderedItemList.CloudRecentStickers), emit: emit, complete: complete) { value in
                value
            }
        case .stickersSaved:
            return observe(orderedMediaList(listId: Namespaces.OrderedItemList.CloudSavedStickers), emit: emit, complete: complete) { value in
                value
            }
        case .stickersSavedGifs:
            return observe(orderedMediaList(listId: Namespaces.OrderedItemList.CloudRecentGifs), emit: emit, complete: complete) { value in
                value
            }
        case .stickersSearch:
            return observe(engine.stickers.searchStickers(query: arguments.string(0), emoticon: (arguments.strings(1))!, inputLanguageCode: arguments.string(2) ?? "", scope: arguments.string(3).map(stickerScope) ?? [.installed, .remote]), emit: emit, complete: complete) { value in
                .record(["items": projectList(value.items, project), "isFinal": .bool(value.isFinalResult)])
            }
        case .stickersSearchEmoji:
            return observe(engine.stickers.searchEmoji(query: arguments.string(0), emoticon: (arguments.strings(1))!, inputLanguageCode: arguments.string(2) ?? ""), emit: emit, complete: complete) { value in
                .record(["items": projectList(value.items, project), "isFinal": .bool(value.isFinalResult)])
            }
        case .stickersSearchEmojiKeywords:
            return observe(engine.stickers.searchEmojiKeywords(inputLanguageCode: (arguments.string(0))!, query: (arguments.string(1))!, completeMatch: (arguments.bool(2))!), once: true, emit: emit, complete: complete) { value in
                projectList(value) { project($0) }
            }
        case .stickersSearchEmojiPacks:
            return observe(liveSearchInstalledPacks(query: (arguments.string(0))!, namespace: Namespaces.ItemCollection.CloudEmojiPacks), emit: emit, complete: complete) { value in
                value
            }
        case .stickersSearchPacks:
            return observe(liveSearchInstalledPacks(query: (arguments.string(0))!, namespace: Namespaces.ItemCollection.CloudStickerPacks), emit: emit, complete: complete) { value in
                value
            }
        case .stickersSearchRemoteEmojiPacks:
            return observe(engine.stickers.searchEmojiSetsRemotely(query: (arguments.string(0))!), once: true, emit: emit, complete: complete) { value in
                project(value)
            }
        case .stickersSearchRemotePacks:
            return observe(engine.stickers.searchStickerSetsRemotely(query: (arguments.string(0))!), once: true, emit: emit, complete: complete) { value in
                project(value)
            }
        case .stickersSuggestPackName:
            return observe(engine.stickers.getStickerSetShortNameSuggestion(title: (arguments.string(0))!), once: true, emit: emit, complete: complete) { value in
                projectOptional(value) { project($0) }
            }
        case .stickersValidatePackName:
            return observe(engine.stickers.validateStickerSetShortNameInteractive(shortName: (arguments.string(0))!), emit: emit, complete: complete) { value in
                project(value)
            }
        case .storiesAllUploadProgress:
            return observe(engine.messages.allStoriesUploadProgress(), emit: emit, complete: complete) { value in
                projectPeerMap(value, value: project)
            }
        case .storiesGet:
            return observe(engine.messages.getStory(peerId: (arguments.peerId(0).map(peerID))!, id: (arguments.int32(1))!), once: true, emit: emit, complete: complete) { value in
                projectOptional(value) { project($0) }
            }
        case .storiesLink:
            return observe(engine.messages.exportStoryLink(peerId: (arguments.peerId(0).map(peerID))!, id: (arguments.int32(1))!), once: true, emit: emit, complete: complete) { value in
                projectOptional(value) { project($0) }
            }
        case .storiesPeerActive:
            return observe(peerActiveStories((arguments.peerId(0).map(peerID))!), emit: emit, complete: complete) { value in
                value
            }
        case .storiesPeerArchive:
            return observe(peerStoryList(peerId: (arguments.peerId(0).map(peerID))!, isArchived: true), emit: emit, complete: complete) { value in
                value
            }
        case .storiesPeerPinned:
            return observe(peerStoryList(peerId: (arguments.peerId(0).map(peerID))!, isArchived: false), emit: emit, complete: complete) { value in
                value
            }
        case .storiesPeerReady:
            return observe(engine.messages.peerStoriesAreReady(id: (arguments.peerId(0).map(peerID))!, minId: (arguments.int32(1))!), emit: emit, complete: complete) { value in
                project(value)
            }
        case .storiesPeerStats:
            return observe(engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.StoryStats(id: (arguments.peerId(0).map(peerID))!)), emit: emit, complete: complete) { value in
                projectOptional(value, projectStoryStats)
            }
        case .storiesPendingId:
            let value = engine.messages.lookUpPendingStoryIdMapping(peerId: (arguments.peerId(0).map(peerID))!, stableId: (arguments.int32(1))!)
            emit(projectOptional(value) { project($0) })
            complete()
            return {}
        case .storiesPendingUploads:
            return observe(engine.messages.pendingStoryUploads(), emit: emit, complete: complete) { value in
                projectMap(value, key: { String($0) }, value: project)
            }
        case .storiesSendAsChannels:
            return observe(engine.peers.channelsForStories(), once: true, emit: emit, complete: complete) { value in
                projectList(value) { project($0) }
            }
        case .storiesSendAsPeers:
            return observe(engine.peers.liveStorySendAsAvailablePeers(peerId: (arguments.peerId(0).map(peerID))!), once: true, emit: emit, complete: complete) { value in
                projectList(value) { project($0) }
            }
        case .storiesSubscriptions:
            return observe(engine.messages.storySubscriptions(isHidden: (arguments.bool(0))!, tempKeepNewlyArchived: arguments.bool(1) ?? false), emit: emit, complete: complete) { value in
                project(value)
            }
        case .storiesUploadEvents:
            return observe(engine.messages.allStoriesUploadEvents(), emit: emit, complete: complete) { value in
                .record(["localId": project(value.0), "serverId": project(value.1)])
            }
        case .storiesUploadProgress:
            return observe(engine.messages.storyUploadProgress(stableId: (arguments.int32(0))!), emit: emit, complete: complete) { value in
                project(value)
            }
        case .themesChatThemes:
            return observe(engine.themes.getChatThemes(accountManager: accountManager, forceUpdate: arguments.bool(0) ?? false, onlyCached: arguments.bool(1) ?? false), emit: emit, complete: complete) { value in
                projectList(value) { project($0) }
            }
        case .themesList:
            return observe(engine.themes.themes(accountManager: accountManager, forceUpdate: arguments.bool(0) ?? false), emit: emit, complete: complete) { value in
                projectList(value) { project($0) }
            }
        case .themesWallpapers:
            return observe(engine.themes.wallpapers(forceUpdate: arguments.bool(0) ?? false), emit: emit, complete: complete) { value in
                projectList(value) { project($0) }
            }
        }
    }
}

extension LoomTelegramEngineWriteBackend {
    func executeGeneratedWrite(_ operation: TelegramWriteOperation, arguments: TelegramReadArguments,
                               completion: @escaping (Result<TelegramWriteExecutionResult, TelegramAPIError>) -> Void) {
        switch operation {
        case .editMessage:
            guard let messageId = arguments.messageId(0).map(messageID) else {
                return completion(.failure(TelegramAPIError(.invalidArguments, operation: operation.rawValue)))
            }
            guard let text = arguments.string(1) else {
                return completion(.failure(TelegramAPIError(.invalidArguments, operation: operation.rawValue)))
            }
            capture(currentMessageText(messageId)) { [self] previous in
                perform(operation, arguments: arguments, previous: previous, engine.messages.requestEditMessage(messageId: messageId, text: text, media: .keep, entities: nil, richText: nil, inlineStickers: [:]), completion: completion,
                        result: { value in [:] }, undoValue: { _ in .null })
            }
        case .deleteMessages:
            guard let messageIds = arguments.messageIds(1)?.map(messageID) else {
                return completion(.failure(TelegramAPIError(.invalidArguments, operation: operation.rawValue)))
            }
            perform(operation, arguments: arguments, previous: nil, engine.messages.deleteMessagesInteractively(messageIds: messageIds, type: .forEveryone), completion: completion,
                    result: { value in [:] }, undoValue: { value in .null })
        case .closePoll:
            guard let messageId = arguments.messageId(0).map(messageID) else {
                return completion(.failure(TelegramAPIError(.invalidArguments, operation: operation.rawValue)))
            }
            perform(operation, arguments: arguments, previous: nil, engine.messages.requestClosePoll(messageId: messageId), completion: completion,
                    result: { value in [:] }, undoValue: { value in .null })
        case .unpinAllMessages:
            guard let peerId = arguments.peerId(0).map(peerID) else {
                return completion(.failure(TelegramAPIError(.invalidArguments, operation: operation.rawValue)))
            }
            let threadId = arguments.int64(1)
            perform(operation, arguments: arguments, previous: nil, engine.messages.requestUnpinAllMessages(peerId: peerId, threadId: threadId), completion: completion,
                    result: { value in [:] }, undoValue: { value in .null })
        case .markTopicRead:
            guard let peerId = arguments.peerId(0).map(peerID) else {
                return completion(.failure(TelegramAPIError(.invalidArguments, operation: operation.rawValue)))
            }
            guard let threadId = arguments.int64(1) else {
                return completion(.failure(TelegramAPIError(.invalidArguments, operation: operation.rawValue)))
            }
            perform(operation, arguments: arguments, previous: nil, engine.messages.markForumThreadAsRead(peerId: peerId, threadId: threadId), completion: completion,
                    result: { value in [:] }, undoValue: { value in .null })
        case .archiveChat:
            guard let peerId = arguments.peerId(0).map(peerID) else {
                return completion(.failure(TelegramAPIError(.invalidArguments, operation: operation.rawValue)))
            }
            perform(operation, arguments: arguments, previous: nil, engine.peers.updatePeersGroupIdInteractively(peerIds: [peerId], groupId: .archive), completion: completion,
                    result: { value in [:] }, undoValue: { value in .null })
        case .unarchiveChat:
            guard let peerId = arguments.peerId(0).map(peerID) else {
                return completion(.failure(TelegramAPIError(.invalidArguments, operation: operation.rawValue)))
            }
            perform(operation, arguments: arguments, previous: nil, engine.peers.updatePeersGroupIdInteractively(peerIds: [peerId], groupId: .root), completion: completion,
                    result: { value in [:] }, undoValue: { value in .null })
        case .pinChat:
            guard let peerId = arguments.peerId(0).map(peerID) else {
                return completion(.failure(TelegramAPIError(.invalidArguments, operation: operation.rawValue)))
            }
            perform(operation, arguments: arguments, previous: nil, setChatPinned(peerId, pinned: true), completion: completion,
                    result: { value in [:] }, undoValue: { value in value.map(Value.bool) ?? .null })
        case .unpinChat:
            guard let peerId = arguments.peerId(0).map(peerID) else {
                return completion(.failure(TelegramAPIError(.invalidArguments, operation: operation.rawValue)))
            }
            perform(operation, arguments: arguments, previous: nil, setChatPinned(peerId, pinned: false), completion: completion,
                    result: { value in [:] }, undoValue: { value in value.map(Value.bool) ?? .null })
        case .markChatUnread:
            guard let peerId = arguments.peerId(0).map(peerID) else {
                return completion(.failure(TelegramAPIError(.invalidArguments, operation: operation.rawValue)))
            }
            perform(operation, arguments: arguments, previous: nil, engine.messages.togglePeersUnreadMarkInteractively(peerIds: [peerId], setToValue: true), completion: completion,
                    result: { value in [:] }, undoValue: { value in .null })
        case .removeFromFolder:
            guard let folderId = arguments.int32(0) else {
                return completion(.failure(TelegramAPIError(.invalidArguments, operation: operation.rawValue)))
            }
            guard let peerId = arguments.peerId(1).map(peerID) else {
                return completion(.failure(TelegramAPIError(.invalidArguments, operation: operation.rawValue)))
            }
            perform(operation, arguments: arguments, previous: nil, setChatInFolder(folderId, peerId: peerId, included: false), completion: completion,
                    result: { value in [:] }, undoValue: { value in value.map(Value.bool) ?? .null })
        case .setChatTitle:
            guard let peerId = arguments.peerId(0).map(peerID) else {
                return completion(.failure(TelegramAPIError(.invalidArguments, operation: operation.rawValue)))
            }
            guard let title = arguments.string(1) else {
                return completion(.failure(TelegramAPIError(.invalidArguments, operation: operation.rawValue)))
            }
            capture(currentPeerTitle(peerId)) { [self] previous in
                perform(operation, arguments: arguments, previous: previous, engine.peers.updatePeerTitle(peerId: peerId, title: title), completion: completion,
                        result: { value in [:] }, undoValue: { _ in .null })
            }
        case .setChatDescription:
            guard let peerId = arguments.peerId(0).map(peerID) else {
                return completion(.failure(TelegramAPIError(.invalidArguments, operation: operation.rawValue)))
            }
            guard let description = arguments.string(1) else {
                return completion(.failure(TelegramAPIError(.invalidArguments, operation: operation.rawValue)))
            }
            capture(currentPeerDescription(peerId)) { [self] previous in
                perform(operation, arguments: arguments, previous: previous, engine.peers.updatePeerDescription(peerId: peerId, description: description.isEmpty ? nil : description), completion: completion,
                        result: { value in [:] }, undoValue: { _ in .null })
            }
        case .createTopic:
            guard let peerId = arguments.peerId(0).map(peerID) else {
                return completion(.failure(TelegramAPIError(.invalidArguments, operation: operation.rawValue)))
            }
            guard let title = arguments.string(1) else {
                return completion(.failure(TelegramAPIError(.invalidArguments, operation: operation.rawValue)))
            }
            perform(operation, arguments: arguments, previous: nil, engine.peers.createForumChannelTopic(id: peerId, title: title, iconColor: 0x6FB9F0, iconFileId: nil), completion: completion,
                    result: { value in ["threadId": value.map { Value.string(String($0)) } ?? .null] }, undoValue: { value in value.map { Value.string(String($0)) } ?? .null })
        case .closeTopic:
            guard let peerId = arguments.peerId(0).map(peerID) else {
                return completion(.failure(TelegramAPIError(.invalidArguments, operation: operation.rawValue)))
            }
            guard let threadId = arguments.int64(1) else {
                return completion(.failure(TelegramAPIError(.invalidArguments, operation: operation.rawValue)))
            }
            perform(operation, arguments: arguments, previous: nil, engine.peers.setForumChannelTopicClosed(id: peerId, threadId: threadId, isClosed: true), completion: completion,
                    result: { value in [:] }, undoValue: { value in .null })
        case .reopenTopic:
            guard let peerId = arguments.peerId(0).map(peerID) else {
                return completion(.failure(TelegramAPIError(.invalidArguments, operation: operation.rawValue)))
            }
            guard let threadId = arguments.int64(1) else {
                return completion(.failure(TelegramAPIError(.invalidArguments, operation: operation.rawValue)))
            }
            perform(operation, arguments: arguments, previous: nil, engine.peers.setForumChannelTopicClosed(id: peerId, threadId: threadId, isClosed: false), completion: completion,
                    result: { value in [:] }, undoValue: { value in .null })
        case .addContact:
            guard let peerId = arguments.peerId(0).map(peerID) else {
                return completion(.failure(TelegramAPIError(.invalidArguments, operation: operation.rawValue)))
            }
            guard let firstName = arguments.string(1) else {
                return completion(.failure(TelegramAPIError(.invalidArguments, operation: operation.rawValue)))
            }
            let lastName = arguments.string(2) ?? ""
            capture(currentContactName(peerId)) { [self] previous in
                perform(operation, arguments: arguments, previous: previous, engine.contacts.addContactInteractively(peerId: peerId, firstName: firstName, lastName: lastName, phoneNumber: "", noteText: "", noteEntities: [], addToPrivacyExceptions: false), completion: completion,
                        result: { value in [:] }, undoValue: { _ in .null })
            }
        default:
            completion(.failure(TelegramAPIError(.featureUnavailable, operation: operation.rawValue)))
        }
    }

    func executeGeneratedUndo(_ operation: TelegramWriteOperation, arguments: TelegramReadArguments, previous: Value,
                              completion: @escaping (Result<Value, TelegramAPIError>) -> Void) {
        switch operation {
        case .editMessage:
            guard let messageId = arguments.messageId(0).map(messageID) else {
                return completion(.failure(TelegramAPIError(.undoUnavailable, operation: operation.rawValue)))
            }
            revert(operation, engine.messages.requestEditMessage(messageId: messageId, text: previous.asString ?? "", media: .keep, entities: nil, richText: nil, inlineStickers: [:]), completion: completion)
        case .archiveChat:
            guard let peerId = arguments.peerId(0).map(peerID) else {
                return completion(.failure(TelegramAPIError(.undoUnavailable, operation: operation.rawValue)))
            }
            revert(operation, engine.peers.updatePeersGroupIdInteractively(peerIds: [peerId], groupId: .root), completion: completion)
        case .unarchiveChat:
            guard let peerId = arguments.peerId(0).map(peerID) else {
                return completion(.failure(TelegramAPIError(.undoUnavailable, operation: operation.rawValue)))
            }
            revert(operation, engine.peers.updatePeersGroupIdInteractively(peerIds: [peerId], groupId: .archive), completion: completion)
        case .pinChat:
            guard let peerId = arguments.peerId(0).map(peerID) else {
                return completion(.failure(TelegramAPIError(.undoUnavailable, operation: operation.rawValue)))
            }
            revert(operation, setChatPinned(peerId, pinned: previous == .bool(true)), completion: completion)
        case .unpinChat:
            guard let peerId = arguments.peerId(0).map(peerID) else {
                return completion(.failure(TelegramAPIError(.undoUnavailable, operation: operation.rawValue)))
            }
            revert(operation, setChatPinned(peerId, pinned: previous != .bool(false)), completion: completion)
        case .markChatUnread:
            guard let peerId = arguments.peerId(0).map(peerID) else {
                return completion(.failure(TelegramAPIError(.undoUnavailable, operation: operation.rawValue)))
            }
            revert(operation, engine.messages.togglePeersUnreadMarkInteractively(peerIds: [peerId], setToValue: false), completion: completion)
        case .removeFromFolder:
            guard let folderId = arguments.int32(0) else {
                return completion(.failure(TelegramAPIError(.undoUnavailable, operation: operation.rawValue)))
            }
            guard let peerId = arguments.peerId(1).map(peerID) else {
                return completion(.failure(TelegramAPIError(.undoUnavailable, operation: operation.rawValue)))
            }
            revert(operation, setChatInFolder(folderId, peerId: peerId, included: previous == .bool(true)), completion: completion)
        case .setChatTitle:
            guard let peerId = arguments.peerId(0).map(peerID) else {
                return completion(.failure(TelegramAPIError(.undoUnavailable, operation: operation.rawValue)))
            }
            guard let title = arguments.string(1) else {
                return completion(.failure(TelegramAPIError(.undoUnavailable, operation: operation.rawValue)))
            }
            revert(operation, engine.peers.updatePeerTitle(peerId: peerId, title: previous.asString ?? title), completion: completion)
        case .setChatDescription:
            guard let peerId = arguments.peerId(0).map(peerID) else {
                return completion(.failure(TelegramAPIError(.undoUnavailable, operation: operation.rawValue)))
            }
            revert(operation, engine.peers.updatePeerDescription(peerId: peerId, description: previous.asString), completion: completion)
        case .createTopic:
            guard let peerId = arguments.peerId(0).map(peerID) else {
                return completion(.failure(TelegramAPIError(.undoUnavailable, operation: operation.rawValue)))
            }
            revert(operation, removeCreatedTopic(peerId, threadId: previous), completion: completion)
        case .closeTopic:
            guard let peerId = arguments.peerId(0).map(peerID) else {
                return completion(.failure(TelegramAPIError(.undoUnavailable, operation: operation.rawValue)))
            }
            guard let threadId = arguments.int64(1) else {
                return completion(.failure(TelegramAPIError(.undoUnavailable, operation: operation.rawValue)))
            }
            revert(operation, engine.peers.setForumChannelTopicClosed(id: peerId, threadId: threadId, isClosed: false), completion: completion)
        case .reopenTopic:
            guard let peerId = arguments.peerId(0).map(peerID) else {
                return completion(.failure(TelegramAPIError(.undoUnavailable, operation: operation.rawValue)))
            }
            guard let threadId = arguments.int64(1) else {
                return completion(.failure(TelegramAPIError(.undoUnavailable, operation: operation.rawValue)))
            }
            revert(operation, engine.peers.setForumChannelTopicClosed(id: peerId, threadId: threadId, isClosed: true), completion: completion)
        case .addContact:
            guard let peerId = arguments.peerId(0).map(peerID) else {
                return completion(.failure(TelegramAPIError(.undoUnavailable, operation: operation.rawValue)))
            }
            revert(operation, restoreContact(peerId, previous: previous), completion: completion)
        default:
            completion(.failure(TelegramAPIError(.undoUnavailable, operation: operation.rawValue)))
        }
    }
}
