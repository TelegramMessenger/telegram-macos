import Foundation
import Postbox
import TelegramCore

public struct HiddenChatsArchiveState: Equatable {
    public let hiddenUnread: Int
    public let hasVisibleChats: Bool

    public init(hiddenUnread: Int, hasVisibleChats: Bool) {
        self.hiddenUnread = hiddenUnread
        self.hasVisibleChats = hasVisibleChats
    }

    public static let unaffected = HiddenChatsArchiveState(hiddenUnread: 0, hasVisibleChats: true)
}

public struct HiddenChatsVisibility: Equatable {
    public static let privateFolderId: Int32 = -0x4853

    public var hiddenPeerIds: Set<PeerId>
    public var privatePeerIds: Set<PeerId>?
    public var addHintDismissed: Bool

    public init(hiddenPeerIds: Set<PeerId>, privatePeerIds: Set<PeerId>?, addHintDismissed: Bool = false) {
        self.hiddenPeerIds = hiddenPeerIds
        self.privatePeerIds = privatePeerIds
        self.addHintDismissed = addHintDismissed
    }

    public static let unfiltered = HiddenChatsVisibility(hiddenPeerIds: [], privatePeerIds: nil)

    public static let groupPreviewLimit = 8

    public var isPrivate: Bool {
        return self.privatePeerIds != nil
    }

    public func isVisible(_ peerId: PeerId) -> Bool {
        if let privatePeerIds = self.privatePeerIds {
            return privatePeerIds.contains(peerId)
        }
        return !self.hiddenPeerIds.contains(peerId)
    }

    public func isVisible(_ message: Message) -> Bool {
        return self.isVisible(message.id.peerId)
    }

    public func isVisible(_ message: EngineMessage) -> Bool {
        return self.isVisible(message.id.peerId)
    }

    public func allowsActivity(from peerId: PeerId) -> Bool {
        if !self.hiddenPeerIds.contains(peerId) {
            return true
        }
        return self.privatePeerIds?.contains(peerId) ?? false
    }

    public func allowsActivity(from message: Message) -> Bool {
        guard self.allowsActivity(from: message.id.peerId) else {
            return false
        }
        if let associatedPeerId = message.peers[message.id.peerId]?.associatedPeerId {
            return self.allowsActivity(from: associatedPeerId)
        }
        return true
    }

    public func opensWithoutHistory(_ peerId: PeerId) -> Bool {
        return !self.allowsActivity(from: peerId)
    }

    public func showsAsStranger(_ peer: Peer, query: String) -> Bool {
        guard !self.isPrivate, self.hiddenPeerIds.contains(peer.id), let addressName = peer.addressName else {
            return false
        }
        var username = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if username.hasPrefix("@") {
            username.removeFirst()
        }
        return username.count >= 4 && addressName.lowercased().hasPrefix(username)
    }

    public var privateFolder: ChatListFilter {
        var includePeers = ChatListFilterIncludePeers()
        includePeers.setPeers((self.privatePeerIds ?? []).sorted())
        let data = ChatListFilterData(
            isShared: false,
            hasSharedLinks: false,
            categories: [],
            excludeMuted: false,
            excludeRead: false,
            excludeArchived: false,
            includePeers: includePeers,
            excludePeers: [],
            color: nil
        )
        return .filter(id: HiddenChatsVisibility.privateFolderId, title: ChatFolderTitle(text: "", entities: [], enableAnimations: false), emoticon: nil, data: data)
    }

    public func apply(to filter: ChatListFilter?) -> ChatListFilter? {
        if self.isPrivate {
            return self.privateFolder
        }
        guard !self.hiddenPeerIds.isEmpty, case let .filter(id, title, emoticon, data)? = filter else {
            return filter
        }
        var updated = data
        var includePeers = updated.includePeers
        for peerId in includePeers.pinnedPeers where self.hiddenPeerIds.contains(peerId) {
            includePeers.removePinnedPeer(peerId)
        }
        includePeers.setPeers(includePeers.peers.filter { !self.hiddenPeerIds.contains($0) })
        updated.includePeers = includePeers
        let alreadyExcluded = Set(updated.excludePeers)
        updated.excludePeers.append(contentsOf: self.hiddenPeerIds.filter { !alreadyExcluded.contains($0) }.sorted())
        return .filter(id: id, title: title, emoticon: emoticon, data: updated)
    }

    public func apply(to stories: EngineStorySubscriptions) -> EngineStorySubscriptions {
        guard self.isPrivate || !self.hiddenPeerIds.isEmpty else {
            return stories
        }
        let items = stories.items.filter { self.isVisible($0.peer.id) }
        let accountItem = self.isPrivate ? nil : stories.accountItem
        if items.count == stories.items.count && accountItem === stories.accountItem {
            return stories
        }
        return EngineStorySubscriptions(accountItem: accountItem, items: items, hasMoreToken: stories.hasMoreToken)
    }

    public func apply(to list: EngineChatList, archive: HiddenChatsArchiveState = .unaffected) -> EngineChatList {
        if self.isPrivate {
            if list.groupItems.isEmpty && list.additionalItems.isEmpty && list.items.allSatisfy({ self.isVisible($0.renderedPeer.peerId) }) {
                return list
            }
            return EngineChatList(items: list.items.filter { self.isVisible($0.renderedPeer.peerId) }, groupItems: [], additionalItems: [], hasEarlier: list.hasEarlier, hasLater: list.hasLater, isLoading: list.isLoading)
        }
        guard !self.hiddenPeerIds.isEmpty else {
            return list
        }
        var communityChanged = false
        let items = list.items.filter { self.isVisible($0.renderedPeer.peerId) }.map { item -> EngineChatList.Item in
            guard let peer = item.renderedPeer.peer, case .community = peer, let top = item.messages.first, !self.isVisible(top.id.peerId) else {
                return item
            }
            communityChanged = true
            return item.withUpdatedCommunitySummary(messages: [], readCounters: item.readCounters)
        }
        var groupsChanged = false
        let groupItems = list.groupItems.compactMap { group -> EngineChatList.GroupItem? in
            let visible = group.items.filter { self.isVisible($0.peer.peerId) }
            if !group.items.isEmpty && visible.isEmpty && (group.items.count < HiddenChatsVisibility.groupPreviewLimit || (group.id == .archive && !archive.hasVisibleChats)) {
                groupsChanged = true
                return nil
            }
            let topMessage = group.topMessage.flatMap { self.isVisible($0) ? $0 : nil }
            let unreadCount = group.id == .archive ? max(0, group.unreadCount - archive.hiddenUnread) : group.unreadCount
            if visible.count == group.items.count && topMessage?.id == group.topMessage?.id && unreadCount == group.unreadCount {
                return group
            }
            groupsChanged = true
            return EngineChatList.GroupItem(id: group.id, topMessage: topMessage, items: visible, unreadCount: unreadCount)
        }
        let additionalItems = list.additionalItems.filter { self.isVisible($0.item.renderedPeer.peerId) }
        if items.count == list.items.count && additionalItems.count == list.additionalItems.count && !groupsChanged && !communityChanged {
            return list
        }
        return EngineChatList(items: items, groupItems: groupItems, additionalItems: additionalItems, hasEarlier: list.hasEarlier, hasLater: list.hasLater, isLoading: list.isLoading)
    }
}
