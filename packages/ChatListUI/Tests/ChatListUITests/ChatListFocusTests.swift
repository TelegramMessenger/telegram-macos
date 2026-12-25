import XCTest
import Postbox
import TelegramCore
@testable import ChatListUI

final class ChatListFocusTests: XCTestCase {
    private func matches(_ predicate: ChatListFilterPredicate, _ peer: Peer, group: PeerGroupId = .root) -> Bool {
        predicate.includes(peer: peer, groupId: group, isRemovedFromTotalUnreadCount: false,
                           isUnread: true, isContact: true, messageCounterResult: nil)
    }

    func testFocusIntersectsFolderRulesAndKeepsEligiblePinsInOrder() {
        let peers = ChatListLoomBench.sampleUsers(6)
        let pins = peers.prefix(3).map { $0.id }
        let folder = ChatListFilterPredicate(
            includePeerIds: [peers[3].id], excludePeerIds: [peers[4].id], pinnedPeerIds: pins,
            messageCounterKind: .mention, includeAdditionalPeerGroupIds: [],
            include: { _, _, unread, _, _ in unread }
        )
        let ids = Set(peers.dropFirst().map { $0.id.toInt64() })
        let scope = ChatListFocusScope.root(archivePeerIds: [peers[3].id, peers[5].id])
        let allow = focusChatListPredicate(folder, selection: .init(excluding: false, peerIds: ids), pinnedPeerIds: [], scope: scope)
        XCTAssertEqual(allow.pinnedPeerIds, Array(pins.dropFirst()))
        XCTAssertEqual(allow.messageCounterKind, .mention)
        XCTAssertFalse(matches(allow, peers[0]))
        XCTAssertTrue(matches(allow, peers[3], group: Namespaces.PeerGroup.archive))
        XCTAssertFalse(matches(allow, peers[4]))
        XCTAssertFalse(matches(allow, peers[5], group: Namespaces.PeerGroup.archive))
        let deny = focusChatListPredicate(folder, selection: .init(excluding: true, peerIds: ids), pinnedPeerIds: [], scope: scope)
        XCTAssertEqual(deny.pinnedPeerIds, [peers[0].id])
        XCTAssertFalse(matches(deny, peers[3], group: Namespaces.PeerGroup.archive))
    }

    func testArchiveDoesNotAdmitSelectedRootPeersAndEmptySelectionsHaveOppositeEffects() {
        let peers = ChatListLoomBench.sampleUsers(2)
        let scope = ChatListFocusScope.archive(peerIds: [peers[0].id])
        let allowNone = focusChatListPredicate(nil, selection: .init(excluding: false, peerIds: []), pinnedPeerIds: [], scope: scope)
        let denyNone = focusChatListPredicate(nil, selection: .init(excluding: true, peerIds: []), pinnedPeerIds: [], scope: scope)
        XCTAssertFalse(matches(allowNone, peers[0], group: Namespaces.PeerGroup.archive))
        XCTAssertTrue(matches(denyNone, peers[0], group: Namespaces.PeerGroup.archive))
        XCTAssertFalse(matches(denyNone, peers[1]))
    }

    func testFocusNoticeRequiresAnOtherwiseNonemptyFolderAndACompletePage() {
        func list(earlier: Bool = false, later: Bool = false, loading: Bool = false) -> EngineChatList {
            EngineChatList(items: [], groupItems: [], additionalItems: [], hasEarlier: earlier, hasLater: later, isLoading: loading)
        }
        XCTAssertFalse(focusHidesFolder(list(), hadChats: false))
        XCTAssertFalse(focusHidesFolder(list(earlier: true), hadChats: true))
        XCTAssertFalse(focusHidesFolder(list(later: true), hadChats: true))
        XCTAssertFalse(focusHidesFolder(list(loading: true), hadChats: true))
        XCTAssertTrue(focusHidesFolder(list(), hadChats: true))
        let plain = UIChatListEntry.empty(.allChats, .plain, .dual, nil, hideContent: false)
        let filtered = UIChatListEntry.empty(.allChats, .plain, .dual, nil, hideContent: false, hiddenByFocus: true)
        XCTAssertEqual(plain.stableId, filtered.stableId)
        XCTAssertNotEqual(plain, filtered)
    }
}
