import ChatHistoryModel
import Foundation
import LoomCore
import LoomUI
import SwiftSignalKit
import Postbox
import TelegramCore
import InAppSettings
import TelegramContext
import TelegramTheme
import TelegramUtils
import HTMLBubbles

public enum UIChatListEntryId : Hashable {
    case chatId(EngineChatList.Item.Id, PeerId, Int32)
    case groupId(EngineChatList.Group)
    case forum(PeerId)
    case empty
    case loading
    case systemDeprecated
    case sharedFolderUpdated
    case space
    case suspicious
    case birthdays
    case grace
    case custom
    case auction
    case htmlDemo(String)
    case aiAssistant
    case aiChat(Int32)
}

public struct UIChatAdditionalItem : Equatable {
    public let item: EngineChatList.AdditionalItem
    public let index: Int
}

public enum UIChatListEntry : Comparable {

    case chat(EngineChatList.Item, [PeerListState.InputActivities.Activity], UIChatAdditionalItem?, filter: ChatListFilter, generalStatus: ItemHideStatus?, selectedForum: PeerId?, appearMode: PeerListState.AppearMode, hideContent: Bool, folders: FilterData?, communityCategories: [PeerId: ChatListFilterPeerCategories], canPreviewChat: Bool, assistantReply: Bool)
    case group(Int, EngineChatList.GroupItem, Bool, ItemHideStatus, PeerListState.AppearMode, Bool, EngineStorySubscriptions?)
    case empty(ChatListFilter, PeerListMode, SplitViewState, PeerEquatable?, hideContent: Bool, hiddenByFocus: Bool = false)
    case systemDeprecated(ChatListFilter)
    case auction
    case sharedFolderUpdated(ChatFolderUpdates)
    case suspicious(NewSessionReview)
    case birthdays([UIChatListBirthday])
    case custom(any UIChatListTextAction)
    case grace(Bool)
    case space
    case loading(ChatListFilter)
    case htmlDemo(Int, String)
    case aiAssistant(ChatListAIAssistantItem)
    case aiChat(ChatListAIChatItem, appearMode: PeerListState.AppearMode, hideContent: Bool)
    private static let revealFields = LoomShape.of(sorted: [
        "all", "archived", "canClose", "canDelete", "closed", "forum", "hasUnreadMessages",
        "markedUnread", "mention", "muted", "pinned", "secret", "topic"
    ])

    func revealData(_ group: EngineChatList.Group, context: any AccountContextProtocol) -> Value {
        guard case let .chat(chat, _, nil, filter, _, _, _, _, _, _, _, _) = self,
              !context.isFrozen, context.layout != .minimisize else { return .null }
        let id = chat.renderedPeer.peerId
        guard id != context.peerId, id != servicePeerId, id != verifyCodePeerId else { return .null }
        let peer = chat.renderedPeer.peers[id]?._asPeer()
        var rights: ForumTopicActionPermissions?
        var closed: Bool?
        if case let .forum(topic) = chat.id, let data = chat.threadData {
            closed = data.isClosed
            if let channel = peer as? TelegramChannel {
                rights = ForumTopicActionPermissions(threadId: topic, ownedByMe: data.isOwnedByMe,
                    managesTopics: channel.hasPermission(.manageTopics), deletesMessages: channel.hasPermission(.deleteAllMessages))
            }
        }
        return .record(LoomRecord(shape: Self.revealFields, values: [
            .bool(filter == .allChats), .bool(group != .root), .bool(rights?.canClose == true), .bool(rights?.canDelete == true),
            .bool(closed == true), .bool(peer?.isForumOrMonoForum == true), .bool((chat.readCounters?.count ?? 0) > 0),
            .bool(chat.readCounters?.markedUnread == true), .bool(chat.hasUnseenMentions), .bool(chat.isMuted),
            .bool(index.pinningIndex != nil), .bool(peer is TelegramSecretChat), .bool(closed != nil)
        ]))
    }

    public static func == (lhs: UIChatListEntry, rhs: UIChatListEntry) -> Bool {
        switch lhs {
        case let .chat(entry, activity, additionItem, filter, generalStatus, selectedForum, appearMode, hideContent, folders, communityCategories, canPreviewChat, assistantReply):
            guard case let .chat(other, _, _, _, _, _, _, _, _, _, _, _) = rhs, entry === other || entry == other,
                  case .chat(_, activity, additionItem, filter, generalStatus, selectedForum, appearMode, hideContent, folders, communityCategories, canPreviewChat, assistantReply) = rhs else {
                return false
            }
            return true
        case let .group(index, item, animated, isHidden, appearMode, hideContent, storyState):
            if case .group(index, item, animated, isHidden, appearMode, hideContent, storyState) = rhs { return true }
        case let .empty(filter, mode, state, peer, hideContent, hiddenByFocus):
            if case .empty(filter, mode, state, peer, hideContent, hiddenByFocus) = rhs { return true }
        case let .systemDeprecated(filter):
            if case .systemDeprecated(filter) = rhs { return true }
        case let .birthdays(birthdays):
            if case .birthdays(birthdays) = rhs { return true }
        case let .grace(canClose):
            if case .grace(canClose) = rhs { return true }
        case .space:
            if case .space = rhs { return true }
        case let .sharedFolderUpdated(updates):
            if case .sharedFolderUpdated(updates) = rhs { return true }
        case let .suspicious(session):
            if case .suspicious(session) = rhs { return true }
        case let .custom(lhsAction):
            if case let .custom(rhsAction) = rhs {
                return lhsAction.isEqual(rhsAction)
            }
        case let .loading(filter):
            if case .loading(filter) = rhs { return true }
        case .auction:
            if case .auction = rhs { return true }
        case let .aiAssistant(item):
            if case .aiAssistant(item) = rhs { return true }
        case let .aiChat(item, appearMode, hideContent):
            if case .aiChat(item, appearMode, hideContent) = rhs { return true }
        case let .htmlDemo(index, id):
            if case .htmlDemo(index, id) = rhs { return true }
        }
        return false
    }

    public var index: ChatListIndex {
        switch self {
        case let .chat(entry, _, additionItem, _, _, _, _, _, _, _, _, _):
            if let additionItem = additionItem {
                var current = MessageIndex.absoluteUpperBound().globalPredecessor()
                for _ in 0 ..< additionItem.index {
                    current = current.globalPredecessor()
                }
                return ChatListIndex(pinningIndex: 0, messageIndex: current)
            }
            switch entry.index {
            case let .chatList(index):
                return index
            case let .forum(pinnedIndex, timestamp, threadId, namespace, id):
                let index: UInt16?

                if threadId == 1, entry.threadData?.isHidden == true {
                    index = 0
                } else {
                    switch pinnedIndex {
                    case .none:
                        index = nil
                    case let .index(value):
                        index = UInt16(value + 1)
                    }
                }

                return ChatListIndex(pinningIndex: index, messageIndex: .init(id: MessageId(peerId: entry.renderedPeer.peerId, namespace: namespace, id: id), timestamp: timestamp))
            }
        case .space:
            return ChatListIndex(pinningIndex: 0, messageIndex: MessageIndex.absoluteUpperBound())
        case let .group(id, _, _, _, _, _, _):
            var index = MessageIndex.absoluteUpperBound().globalPredecessor().globalPredecessor()
            for _ in 0 ..< id {
                index = index.peerLocalPredecessor()
            }
            return ChatListIndex(pinningIndex: 0, messageIndex: index)
        case .empty, .systemDeprecated, .suspicious, .sharedFolderUpdated:
            return ChatListIndex(pinningIndex: 0, messageIndex: MessageIndex.absoluteUpperBound().globalPredecessor().globalPredecessor())
        case .birthdays, .custom, .grace:
            return ChatListIndex(pinningIndex: 0, messageIndex: MessageIndex.absoluteUpperBound().globalSuccessor())
        case .loading, .auction, .aiAssistant:
            return ChatListIndex(pinningIndex: 0, messageIndex: MessageIndex.absoluteUpperBound().globalPredecessor())
        case let .aiChat(item, _, _):
            return UIChatListEntry.aiChatIndex(item)
        case let .htmlDemo(index, _):
            var messageIndex = MessageIndex.absoluteUpperBound().globalPredecessor().globalPredecessor().globalPredecessor()
            for _ in 0 ..< index {
                messageIndex = messageIndex.globalPredecessor()
            }
            return ChatListIndex(pinningIndex: 0, messageIndex: messageIndex)
        }
    }

    public static func < (lhs: UIChatListEntry, rhs: UIChatListEntry) -> Bool {
       return lhs.index < rhs.index
    }

    public var stableId: UIChatListEntryId {
        switch self {
        case let .chat(entry, _, _, filter, _, _, _, _, _, _, _, _):
            if entry.threadData == nil, let peer = entry.renderedPeer.peer, peerIsChannelForum(peer._asPeer()) {
                return .forum(entry.renderedPeer.peerId)
            } else {
                return .chatId(entry.id, entry.renderedPeer.peerId, filter.folderSharingId)
            }
        case let .group(_, group, _, _, _, _, _):
            return .groupId(group.id)
        case .empty:
            return .empty
        case .systemDeprecated:
            return .systemDeprecated
        case .sharedFolderUpdated:
            return .sharedFolderUpdated
        case .loading:
            return .loading
        case .suspicious:
            return .suspicious
        case .birthdays:
            return .birthdays
        case .custom:
            return .custom
        case .auction:
            return .auction
        case .grace:
            return .grace
        case .space:
            return .space
        case let .htmlDemo(_, id):
            return .htmlDemo(id)
        case .aiAssistant:
            return .aiAssistant
        case let .aiChat(item, _, _):
            return .aiChat(item.id)
        }
    }

    static func aiChatIndex(_ item: ChatListAIChatItem) -> ChatListIndex {
        return ChatListAgentsFolder.index(peerId: item.peer.id, id: item.id, timestamp: item.timestamp, pinned: item.pinned)
    }

}

struct ChatListRowActions {
    let context: any AccountContextProtocol
    let openFilterSettings: (ChatListFilter)->Void
    let createTopic: ()->Void
    let applySharedFolderUpdates:(ChatFolderUpdates)->Void
    let openStory:(StoryInitialIndex?, Bool, Bool)->Void
}

func makeChatListEntryItem(_ entry: AppearanceWrapperEntry<UIChatListEntry>, arguments: ChatListRowActions, initialSize: NSSize, groupId: EngineChatList.Group, listMode: PeerListMode) -> ChatListRow {
    switch entry.entry {
    case let .chat(item, _, addition, filter, hideStatus, _, appearMode, hideContent, _, _, previewChat, assistantReply):
        var pinnedType: ChatListPinnedType = .some
        if let addition = addition {
            pinnedType = .ad(addition.item)
        } else if entry.entry.index.pinningIndex == nil {
            pinnedType = .none
        }
        let messages = item.messages.map {
            $0._asMessage()
        }
        let mode: ChatListRowItem.Mode
        if listMode.isSavedMessages {
            mode = .savedMessages(item.renderedPeer.peerId.toInt64())
        } else {
            if let data = item.threadData, case let .forum(id) = item.id {
                mode = .topic(id, data)
            } else {
                mode = .chat
            }
        }

        return ChatListRowItem(initialSize, context: arguments.context, stableId: entry.entry.stableId, mode: mode, messages: messages, index: entry.entry.index, readState: item.readCounters, draft: item.draft, pinnedType: pinnedType, renderedPeer: item.renderedPeer, forumTopicData: item.forumTopicData, forumTopicItems: item.topForumTopicItems, associatedGroupId: groupId, isMuted: item.isMuted, hasFailed: item.hasFailed, hasUnreadMentions: item.hasUnseenMentions, hasUnreadReactions: item.hasUnseenReactions, hasUnreadVotes: item.hasUnseenPollVotes, hasAssistantReply: assistantReply, filter: filter, hideStatus: hideStatus, appearMode: appearMode, hideContent: hideContent, openStory: arguments.openStory, displayAsTopics: item.displayAsTopicList, canPreviewChat: previewChat)

    case let .group(_, item, animated, hideStatus, appearMode, hideContent, storyState):
        var messages:[Message] = []
        if let message = item.topMessage {
            messages.append(message._asMessage())
        }
        return ChatListRowItem(initialSize, context: arguments.context, stableId: entry.entry.stableId, pinnedType: .none, groupId: item.id, messages: messages, unreadCount: item.unreadCount, animateGroup: animated, hideStatus: hideStatus, appearMode: appearMode, hideContent: hideContent, openStory: arguments.openStory, storyState: storyState)
    case .empty, .loading:
        return ChatListRow(initialSize, stableId: entry.entry.stableId, height: initialSize.height)
    case .systemDeprecated:
        return ChatListRow(initialSize, stableId: entry.entry.stableId, height: 70)
    case .sharedFolderUpdated:
        return ChatListRow(initialSize, stableId: entry.entry.stableId, height: 40)
    case .suspicious:
        return ChatListRow(initialSize, stableId: entry.entry.stableId, height: 64)
    case .grace:
        return ChatListRow(initialSize, stableId: entry.entry.stableId, height: 78)
    case .space, .custom, .birthdays:
        return ChatListRow(initialSize, stableId: entry.entry.stableId)
    case .auction:
        return ChatListRow(initialSize, stableId: entry.entry.stableId, height: 56)
    case let .aiAssistant(item):
        return AIAssistantChatListRowItem(initialSize, context: arguments.context, stableId: entry.entry.stableId, item: item)
    case let .aiChat(item, appearMode, hideContent):
        return AIChatListRowItem(initialSize, context: arguments.context, stableId: entry.entry.stableId, item: item, appearMode: appearMode, hideContent: hideContent)
    case let .htmlDemo(_, id):
        return HTMLDemoChatListRowItem(initialSize, context: arguments.context, stableId: entry.entry.stableId, chat: HTMLDemoCatalog.chat(id)!)
    }
}
