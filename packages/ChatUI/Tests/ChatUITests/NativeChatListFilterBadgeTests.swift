import XCTest
import Postbox
import TelegramCore
@testable import InAppSettings

final class NativeChatListFilterBadgeTests: XCTestCase {
    private func userId(_ id: Int64) -> EnginePeer.Id { .init(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(id)) }
    private func secretChatId(_ id: Int64) -> EnginePeer.Id { .init(namespace: Namespaces.Peer.SecretChat, id: ._internalFromInt64Value(id)) }
    private var forumId: EnginePeer.Id { .init(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(100)) }

    private func folder(categories: ChatListFilterPeerCategories = [], excludeMuted: Bool = false, excludeArchived: Bool = false, include: [EnginePeer.Id] = [], pinned: [EnginePeer.Id] = [], exclude: [EnginePeer.Id] = []) -> ChatListFilterData {
        var includePeers = ChatListFilterIncludePeers()
        for id in include { _ = includePeers.addPeer(id) }
        for id in pinned.reversed() { _ = includePeers.addPinnedPeer(id) }
        return ChatListFilterData(isShared: false, hasSharedLinks: false, categories: categories, excludeMuted: excludeMuted, excludeRead: false, excludeArchived: excludeArchived, includePeers: includePeers, excludePeers: exclude, color: nil)
    }

    private func unread(_ tag: EnginePeerSummaryCounterTags, groupId: EnginePeerGroupId = .root, isMuted: Bool = false, isUnreadInGroupTotals: Bool = true) -> ChatListFilterBadgeChat {
        ChatListFilterBadgeChat(tag: tag, groupId: groupId, isMuted: isMuted, isUnreadInGroupTotals: isUnreadInGroupTotals)
    }

    func testBadgeCorrectionAcrossPinnedSecretMutedArchivedAndForumCases() {
        let u1 = userId(1), u2 = userId(2), u3 = userId(3), s10 = secretChatId(10), f = forumId
        let byUser = [u1: [s10]], bySecret = [s10: u1]
        let cases: [(ChatListFilterData, [EnginePeer.Id: ChatListFilterBadgeChat], [Int])] = [
            (folder(include: [u2], pinned: [u1]), [u1: unread(.nonContact)], [1, 1]),
            (folder(excludeArchived: true, pinned: [u1]), [u1: unread(.nonContact, groupId: Namespaces.PeerGroup.archive)], [1, 1]),
            (folder(categories: [.nonContacts], pinned: [s10], exclude: [u1]), [s10: unread(.nonContact)], [0, 0]),
            (folder(pinned: [s10], exclude: [u1]), [s10: unread(.nonContact)], [1, 1]),
            (folder(categories: [.nonContacts], pinned: [u1], exclude: [u1]), [u1: unread(.nonContact)], [0, 0]),
            (folder(categories: [.nonContacts], excludeMuted: true, pinned: [u1]), [u1: unread(.nonContact, isMuted: true)], [1, 0]),
            (folder(pinned: [u1]), [s10: unread(.nonContact)], [0, 0]),
            (folder(categories: [.nonContacts], pinned: [u1]), [s10: unread(.nonContact)], [0, 0]),
            (folder(include: [u1]), [s10: unread(.nonContact)], [1, 1]),
            (folder(categories: [.nonContacts], exclude: [u1]), [s10: unread(.nonContact)], [-1, -1]),
            (folder(excludeArchived: true, include: [u1]), [u1: unread(.nonContact, groupId: Namespaces.PeerGroup.archive)], [0, 0]),
            (folder(categories: [.groups], include: [u1]), [u1: unread(.nonContact)], [1, 1]),
            (folder(categories: [.nonContacts], include: [u1]), [u1: unread(.nonContact)], [0, 0]),
            (folder(categories: [.nonContacts], excludeMuted: true, include: [u1]), [u1: unread(.nonContact, isMuted: true)], [1, 0]),
            (folder(categories: [.nonContacts], exclude: [u1]), [u1: unread(.nonContact, isMuted: true)], [-1, 0]),
            (folder(categories: [.nonContacts], excludeMuted: true, exclude: [u1]), [u1: unread(.nonContact, isMuted: true)], [0, 0]),
            (folder(categories: [.nonContacts], excludeArchived: true, exclude: [u1]), [u1: unread(.nonContact, groupId: Namespaces.PeerGroup.archive)], [0, 0]),
            (folder(include: [u1], pinned: [u2], exclude: [u3]), [:], [0, 0]),
            (folder(include: [f]), [f: unread(.group, isUnreadInGroupTotals: false)], [1, 0]),
            (folder(categories: [.groups], include: [f]), [f: unread(.group, isUnreadInGroupTotals: false)], [1, 0]),
            (folder(categories: [.groups], excludeMuted: true, pinned: [f]), [f: unread(.group, isUnreadInGroupTotals: false)], [1, 0]),
            (folder(categories: [.groups], exclude: [f]), [f: unread(.group, isUnreadInGroupTotals: false)], [0, 0]),
            (folder(include: [f]), [f: unread(.group)], [1, 1]),
            (folder(categories: [.groups], include: [f]), [f: unread(.group)], [0, 0]),
        ]
        for (data, unreadChats, expected) in cases {
            let v = chatListFilterBadgeCorrection(data: data, unreadChats: unreadChats, secretChatsByUserId: byUser, userIdBySecretChatId: bySecret)
            XCTAssertEqual([v.count, v.unmuted], expected)
        }
    }
}
