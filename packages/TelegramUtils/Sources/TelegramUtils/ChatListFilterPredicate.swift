import Foundation
import InAppSettings
import SwiftSignalKit
import TelegramCore
import LoomCore

public enum ChatListIndexRequest: Equatable {
    case Initial(Int, TableScrollState?)
    case Index(EngineChatList.Item.Index, TableScrollState?)
}

extension ChatListFilter {
    public var isAllChats: Bool {
        if case .allChats = self { return true }
        return false
    }

    public var folderId: Int32 { isAllChats ? -1 : id }

    public var entities: [MessageTextEntity] { if case let .filter(_, title, _, _) = self { title.entities } else { [] } }

    public var title: String {
        if case let .filter(_, title, _, _) = self { return title.text }
        return L.chatList.filterAllChats
    }

    public var enableAnimations: Bool {
        if case let .filter(_, title, _, _) = self { return title.enableAnimations }
        return false
    }

    public func withUpdatedData(_ data: ChatListFilterData) -> ChatListFilter {
        if case let .filter(id, title, emoticon, _) = self {
            return .filter(id: id, title: title, emoticon: emoticon, data: data)
        }
        return self
    }
}

public enum ChatListControllerLocation {
    case chatList(groupId: EnginePeerGroupId)
    case forum(peerId: EnginePeer.Id)
    case savedMessagesChats(peerId: EnginePeer.Id)
}

public struct ChatListViewUpdate {
    public var list: EngineChatList
    public let scroll: TableScrollState?
    public var communityCategories: [EnginePeer.Id: ChatListFilterPeerCategories] = [:]
}

private func applyCommunityChatListSummaries(_ list: EngineChatList, account: Account) -> Signal<EngineChatList, NoError> {
    let communityIds = list.items.compactMap { item -> EnginePeer.Id? in
        if case .community = item.renderedPeer.peer { return item.renderedPeer.peerId }
        return nil
    }
    guard !communityIds.isEmpty else { return .single(list) }
    return TelegramEngine(account: account).messages.communityChatListItemSummaries(communityIds: communityIds) |> map { summaries in
        let newItems = list.items.map { item -> EngineChatList.Item in
            if case .community = item.renderedPeer.peer, let summary = summaries[item.renderedPeer.peerId], summary.hasLinkedPeers {
                return item.withUpdatedCommunitySummary(messages: summary.topMessage.map { [$0] } ?? item.messages, readCounters: summary.readCounters ?? item.readCounters)
            }
            return item
        }
        return EngineChatList(items: newItems, groupItems: list.groupItems, additionalItems: list.additionalItems, hasEarlier: list.hasEarlier, hasLater: list.hasLater, isLoading: list.isLoading)
    }
}

func forumTopicIsMuted(topic: TelegramPeerNotificationSettings, chat: TelegramPeerNotificationSettings?, peer: EngineRawPeer, global: GlobalNotificationSettingsSet, serverNow: Int32) -> Bool {
    PeerMuteRules.isMuted(topic: topic.muteState, chat: chat?.muteState, byDefault: PeerMuteRules.Defaults(global).isMuted(peer), serverNow: serverNow)
}

public func chatListViewForLocation(chatListLocation: ChatListControllerLocation, location: ChatListIndexRequest, filter: ChatListFilter?, account: Account) -> Signal<ChatListViewUpdate, NoError> {
    switch chatListLocation {
    case let .chatList(groupId):
        return communityFilterCategories(account: account) |> mapToSignal { communityCategories in
            let predicate = chatListFilterPredicate(for: filter, communityCategories: communityCategories)
            let scroll: TableScrollState?
            let listSignal: Signal<EngineChatList, NoError>
            switch location {
            case let .Initial(count, state):
                listSignal = account.viewTracker.tailChatListView(groupId: groupId, filterPredicate: predicate, count: count) |> map { EngineChatList($0.0, accountPeerId: account.peerId) }
                scroll = state
            case let .Index(index, state):
                guard case let .chatList(index) = index else { return .never() }
                listSignal = account.viewTracker.aroundChatListView(groupId: groupId, filterPredicate: predicate, index: index, count: 100) |> map { EngineChatList($0.0, accountPeerId: account.peerId) }
                scroll = state
            }
            return listSignal |> mapToSignal {
                applyCommunityChatListSummaries($0, account: account) |> map {
                    ChatListViewUpdate(list: $0, scroll: scroll, communityCategories: communityCategories)
                }
            }
        }
    case let .forum(peerId):
        return TelegramEngine(account: account).messages.threadList(peerId: peerId, isMonoforum: false) |> map { ChatListViewUpdate(list: $0, scroll: nil) }
    case let .savedMessagesChats(peerId):
        let indexKey = EngineRawPostboxViewKey.savedMessagesIndex(peerId: peerId)
        let draftKey = EngineRawPostboxViewKey.chatInterfaceState(peerId: peerId)
        return TelegramEngine(account: account).combinedView(keys: [indexKey, draftKey]) |> map { views in
            guard let view = views.views[indexKey] as? EngineRawMessageHistorySavedMessagesIndexView else { preconditionFailure() }
            let draft = (views.views[draftKey] as? EngineRawChatInterfaceStateView)?.value.flatMap { state -> EngineChatList.Draft? in
                guard state.overrideChatTimestamp != nil, let input = _internal_decodeStoredChatInterfaceState(state: state)?.synchronizeableInputState else { return nil }
                return EngineChatList.Draft(text: input.text, entities: input.entities)
            }
            let items = view.items.reversed().compactMap { item -> EngineChatList.Item? in
                guard let peer = item.peer else { return nil }
                let id = EnginePeer.Id(item.id)
                let message = EngineMessage.Index(id: EngineMessage.Id(peerId: id, namespace: item.index.id.namespace, id: item.index.id.id), timestamp: item.index.timestamp)
                let index = EngineChatListIndex(pinningIndex: item.pinnedIndex.flatMap { UInt16(exactly: $0) }, messageIndex: message)
                let counters = EnginePeerReadCounters(incomingReadId: 0, outgoingReadId: 0, count: Int32(clamping: item.unreadCount), markedUnread: item.markedUnread)
                return EngineChatList.Item(
                    id: .chatList(id), index: .chatList(index), messages: item.topMessage.map { [EngineMessage($0)] } ?? [],
                    readCounters: counters, isMuted: false, draft: id == account.peerId ? draft : nil, threadData: nil,
                    renderedPeer: EngineRenderedPeer(peer: EnginePeer(peer)), presence: nil, hasUnseenMentions: false,
                    hasUnseenReactions: false, hasUnseenPollVotes: false, forumTopicData: nil, topForumTopicItems: [],
                    hasFailed: false, isContact: false, autoremoveTimeout: nil, storyStats: nil, displayAsTopicList: false,
                    isPremiumRequiredToMessage: false, mediaDraftContentType: nil
                )
            }
            let list = EngineChatList(items: items, groupItems: [], additionalItems: [], hasEarlier: false, hasLater: false, isLoading: view.isLoading)
            return ChatListViewUpdate(list: list, scroll: nil)
        }
    }
}
