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
        return TelegramEngine(account: account).messages.threadList(peerId: peerId, isMonoforum: true) |> map { ChatListViewUpdate(list: $0, scroll: nil) }
    }
}
