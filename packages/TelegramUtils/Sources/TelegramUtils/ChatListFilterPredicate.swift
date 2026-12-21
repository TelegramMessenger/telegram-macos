import Foundation
import Postbox
import SwiftSignalKit
import TelegramCore
import LoomAppKit

public enum ChatListIndexRequest: Equatable {
    case Initial(Int, TableScrollState?)
    case Index(EngineChatList.Item.Index, TableScrollState?)
}

extension ChatListFilter {
    public var data: ChatListFilterData? {
        if case let .filter(_, _, _, data) = self { return data }
        return nil
    }

    public var isAllChats: Bool {
        if case .allChats = self { return true }
        return false
    }

    public var title: String {
        if case let .filter(_, title, _, _) = self { return title.text }
        return L.chatList.filterAllChats
    }

    public var enableAnimations: Bool {
        if case let .filter(_, title, _, _) = self { return title.enableAnimations }
        return false
    }

    public var emoticon: String? {
        if case let .filter(_, _, emoticon, _) = self { return emoticon }
        return nil
    }

    public func withUpdatedData(_ data: ChatListFilterData) -> ChatListFilter {
        if case let .filter(id, title, emoticon, _) = self {
            return .filter(id: id, title: title, emoticon: emoticon, data: data)
        }
        return self
    }
}

private func communityFilterCategories(view: PeerView?) -> ChatListFilterPeerCategories {
    let fallback: ChatListFilterPeerCategories = [.groups, .channels]
    guard let view, let cachedData = view.cachedData as? CachedCommunityData, cachedData.about != nil else { return fallback }
    var result: ChatListFilterPeerCategories = []
    for linkedPeer in cachedData.linkedPeers {
        guard let peer = view.peers[linkedPeer.peerId] else { return fallback }
        if peer is TelegramGroup {
            result.insert(.groups)
        } else if let channel = peer as? TelegramChannel {
            result.insert(channel.isChannel ? .channels : .groups)
        } else {
            return fallback
        }
    }
    return result
}

public func communityFilterCategories(account: Account) -> Signal<[PeerId: ChatListFilterPeerCategories], NoError> {
    TelegramEngine(account: account).peers.updatedCommunitiesState()
        |> mapToSignal { state in
            guard let communityIds = state.communityIds, !communityIds.isEmpty else { return .single([:]) }
            let keys = communityIds.map { PostboxViewKey.peer(peerId: $0, components: [.cachedData]) }
            return account.postbox.combinedView(keys: keys)
                |> take(1)
                |> mapToSignal { views in
                    for (communityId, key) in zip(communityIds, keys) {
                        if ((views.views[key] as? PeerView)?.cachedData as? CachedCommunityData)?.about == nil {
                            account.viewTracker.forceUpdateCachedPeerData(peerId: communityId)
                        }
                    }
                    return account.postbox.combinedView(keys: keys)
                }
                |> map { views in
                    Dictionary(zip(communityIds, keys).map { communityId, key in
                        (communityId, communityFilterCategories(view: views.views[key] as? PeerView))
                    }, uniquingKeysWith: { _, last in last })
                }
                |> distinctUntilChanged
        }
}

public func chatListFilterPredicate(for filter: ChatListFilter?, communityCategories: [PeerId: ChatListFilterPeerCategories]) -> ChatListFilterPredicate? {
    guard let filter = filter?.data else { return nil }
    let categories = filter.categories
    return ChatListFilterPredicate(
        includePeerIds: Set(filter.includePeers.peers),
        excludePeerIds: Set(filter.excludePeers),
        pinnedPeerIds: filter.includePeers.pinnedPeers,
        messageCounterKind: filter.excludeRead || filter.excludeMuted ? .mention : nil,
        includeAdditionalPeerGroupIds: filter.excludeArchived ? [] : [Namespaces.PeerGroup.archive],
        include: { peer, isMuted, isUnread, isContact, messageCounterResult in
            if messageCounterResult != true && ((filter.excludeRead && !isUnread) || (filter.excludeMuted && isMuted)) {
                return false
            }
            switch peer {
            case let user as TelegramUser:
                return categories.contains(user.botInfo != nil ? .bots : (isContact ? .contacts : .nonContacts))
            case is TelegramSecretChat:
                return categories.contains(isContact ? .contacts : .nonContacts)
            case is TelegramGroup:
                return categories.contains(.groups)
            case let channel as TelegramChannel:
                if case .group = channel.info { return categories.contains(.groups) }
                return categories.contains(.channels)
            case is TelegramCommunity:
                return !(communityCategories[peer.id] ?? [.groups, .channels]).isDisjoint(with: categories)
            default:
                return true
            }
        }
    )
}

public enum ChatListControllerLocation {
    case chatList(groupId: PeerGroupId)
    case forum(peerId: PeerId)
    case savedMessagesChats(peerId: EnginePeer.Id)
}

public struct ChatListViewUpdate {
    public var list: EngineChatList
    public let scroll: TableScrollState?
    public var communityCategories: [PeerId: ChatListFilterPeerCategories] = [:]
}

private func applyCommunityChatListSummaries(_ list: EngineChatList, account: Account) -> Signal<EngineChatList, NoError> {
    let communityIds = list.items.compactMap { item -> PeerId? in
        if case .community = item.renderedPeer.peer { return item.renderedPeer.peerId }
        return nil
    }
    guard !communityIds.isEmpty else { return .single(list) }
    return communityChatListItemSummaries(postbox: account.postbox, communityIds: communityIds) |> map { summaries in
        let newItems = list.items.map { item -> EngineChatList.Item in
            if case .community = item.renderedPeer.peer, let summary = summaries[item.renderedPeer.peerId], summary.hasLinkedPeers {
                return item.withUpdatedCommunitySummary(messages: summary.topMessage.map { [$0] } ?? item.messages, readCounters: summary.readCounters ?? item.readCounters)
            }
            return item
        }
        return EngineChatList(items: newItems, groupItems: list.groupItems, additionalItems: list.additionalItems, hasEarlier: list.hasEarlier, hasLater: list.hasLater, isLoading: list.isLoading)
    }
}

public func chatListViewForLocation(chatListLocation: ChatListControllerLocation, location: ChatListIndexRequest, filter: ChatListFilter?, account: Account) -> Signal<ChatListViewUpdate, NoError> {
    switch chatListLocation {
    case let .chatList(groupId):
        return communityFilterCategories(account: account) |> mapToSignal { communityCategories in
            let predicate = chatListFilterPredicate(for: filter, communityCategories: communityCategories)
            let signal: Signal<(ChatListView, ViewUpdateType), NoError>
            let scroll: TableScrollState?
            switch location {
            case let .Initial(count, state):
                signal = account.viewTracker.tailChatListView(groupId: groupId, filterPredicate: predicate, count: count)
                scroll = state
            case let .Index(index, state):
                guard case let .chatList(index) = index else { return .never() }
                signal = account.viewTracker.aroundChatListView(groupId: groupId, filterPredicate: predicate, index: index, count: 100)
                scroll = state
            }
            return signal |> mapToSignal { view, _ in
                return applyCommunityChatListSummaries(EngineChatList(view, accountPeerId: account.peerId), account: account) |> map {
                    ChatListViewUpdate(list: $0, scroll: scroll, communityCategories: communityCategories)
                }
            }
        }
    case let .forum(peerId):
        let viewKey: PostboxViewKey = .messageHistoryThreadIndex(id: peerId, summaryComponents: ChatListEntrySummaryComponents(counterKinds: [.mention, .reaction, .pollVote]))
        return account.postbox.combinedView(keys: [viewKey]) |> map { views in
            guard let view = views.views[viewKey] as? MessageHistoryThreadIndexView else { preconditionFailure() }
            let defaultMuted: Bool
            if case .muted = ((view.peerNotificationSettings as? TelegramPeerNotificationSettings) ?? .defaultSettings).muteState {
                defaultMuted = true
            } else {
                defaultMuted = false
            }
            let items: [EngineChatList.Item] = view.items.compactMap { item in
                guard let peer = view.peer, let data = item.info.get(MessageHistoryThreadData.self) else { return nil }
                let isMuted: Bool
                switch data.notificationSettings.muteState {
                case .muted: isMuted = true
                case .unmuted: isMuted = false
                case .default: isMuted = defaultMuted
                }
                let readCounters = EnginePeerReadCounters(state: CombinedPeerReadState(states: [(Namespaces.Message.Cloud, .idBased(maxIncomingReadId: 1, maxOutgoingReadId: 1, maxKnownId: 1, count: data.incomingUnreadCount, markedUnread: false))]), isMuted: false)
                return projectedChatListItem(
                    id: .forum(item.id),
                    index: .forum(pinnedIndex: item.pinnedIndex.map(EngineChatList.Item.PinnedIndex.index) ?? .none, timestamp: item.index.timestamp, threadId: item.id, namespace: item.index.id.namespace, id: item.index.id.id),
                    topMessage: item.topMessage,
                    readCounters: readCounters,
                    isMuted: isMuted,
                    draft: chatListDraft(item.embeddedInterfaceState),
                    threadData: data,
                    peer: peer,
                    unseen: ((item.messageCounters[.mention]?.count ?? 0) > 0, (item.messageCounters[.reaction]?.count ?? 0) > 0, (item.messageCounters[.pollVote]?.count ?? 0) > 0)
                )
            }
            return projectedChatListUpdate(items, isLoading: view.isLoading)
        }
    case let .savedMessagesChats(peerId):
        let viewKey: PostboxViewKey = .savedMessagesIndex(peerId: peerId)
        let interfaceStateKey: PostboxViewKey = .chatInterfaceState(peerId: peerId)
        return account.postbox.combinedView(keys: [viewKey, interfaceStateKey]) |> map { views in
            guard let view = views.views[viewKey] as? MessageHistorySavedMessagesIndexView else { preconditionFailure() }
            let draft = chatListDraft((views.views[interfaceStateKey] as? ChatInterfaceStateView)?.value)
            let items: [EngineChatList.Item] = view.items.compactMap { item in
                guard let sourcePeer = item.peer else { return nil }
                let sourceId = PeerId(item.id)
                let mappedMessageIndex = MessageIndex(id: MessageId(peerId: sourceId, namespace: item.index.id.namespace, id: item.index.id.id), timestamp: item.index.timestamp)
                return projectedChatListItem(
                    id: .chatList(sourceId),
                    index: .chatList(ChatListIndex(pinningIndex: item.pinnedIndex.flatMap(UInt16.init), messageIndex: mappedMessageIndex)),
                    topMessage: item.topMessage,
                    readCounters: EnginePeerReadCounters(incomingReadId: 0, outgoingReadId: 0, count: Int32(item.unreadCount), markedUnread: false),
                    draft: sourceId == account.peerId ? draft : nil,
                    peer: sourcePeer
                )
            }
            return projectedChatListUpdate(items, isLoading: view.isLoading)
        }
    }
}

private func chatListDraft(_ state: StoredPeerChatInterfaceState?) -> EngineChatList.Draft? {
    guard let state, state.overrideChatTimestamp != nil,
          let input = _internal_decodeStoredChatInterfaceState(state: state)?.synchronizeableInputState else { return nil }
    return EngineChatList.Draft(text: input.text, entities: input.entities)
}

private func projectedChatListItem(
    id: EngineChatList.Item.Id,
    index: EngineChatList.Item.Index,
    topMessage: Message?,
    readCounters: EnginePeerReadCounters,
    isMuted: Bool = false,
    draft: EngineChatList.Draft?,
    threadData: MessageHistoryThreadData? = nil,
    peer: Peer,
    unseen: (mentions: Bool, reactions: Bool, pollVotes: Bool) = (false, false, false)
) -> EngineChatList.Item {
    EngineChatList.Item(
        id: id,
        index: index,
        messages: topMessage.map { [EngineMessage($0)] } ?? [],
        readCounters: readCounters,
        isMuted: isMuted,
        draft: draft,
        threadData: threadData,
        renderedPeer: EngineRenderedPeer(peer: EnginePeer(peer)),
        presence: nil,
        hasUnseenMentions: unseen.mentions,
        hasUnseenReactions: unseen.reactions,
        hasUnseenPollVotes: unseen.pollVotes,
        forumTopicData: nil,
        topForumTopicItems: [],
        hasFailed: false,
        isContact: false,
        autoremoveTimeout: nil,
        storyStats: nil,
        displayAsTopicList: false,
        isPremiumRequiredToMessage: false,
        mediaDraftContentType: nil
    )
}

private func projectedChatListUpdate(_ items: [EngineChatList.Item], isLoading: Bool) -> ChatListViewUpdate {
    let list = EngineChatList(
        items: items.reversed(),
        groupItems: [],
        additionalItems: [],
        hasEarlier: false,
        hasLater: false,
        isLoading: isLoading
    )
    return ChatListViewUpdate(list: list, scroll: nil)
}
