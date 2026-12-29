import XCTest
import TelegramCore
import LoomCore
import LoomCompiler
import LoomUI
@testable import ChatListUI

final class ChatListFolderDropTests: XCTestCase {
    private func user(_ id: Int64 = 100, namespace: EnginePeer.Id.Namespace = Namespaces.Peer.CloudUser) -> TelegramUser {
        TelegramUser(id: EnginePeer.Id(namespace: namespace, id: ._internalFromInt64Value(id)), accessHash: nil, firstName: "Drop", lastName: nil, username: nil, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
    }
    private func state(groupId: EnginePeerGroupId? = .root, contact: Bool = false) -> SearchPeerFolderState {
        .init(groupId: groupId, isMuted: false, isUnread: false, isContact: contact, hasUnreadMention: false, communityCategories: [:])
    }
    private func folder(categories: ChatListFilterPeerCategories = [], included: [EnginePeer.Id] = [], excluded: [EnginePeer.Id] = [], pinned: [EnginePeer.Id] = [], shared: Bool = false) -> ChatListFilter {
        var peers = ChatListFilterIncludePeers(); peers.setPeers(included)
        for id in pinned { _ = peers.addPinnedPeer(id) }
        return .filter(id: 7, title: ChatFolderTitle(text: "Work", entities: [], enableAnimations: false), emoticon: nil,
                       data: ChatListFilterData(isShared: shared, hasSharedLinks: shared, categories: categories, excludeMuted: false, excludeRead: false, excludeArchived: false, includePeers: peers, excludePeers: excluded, color: nil))
    }

    func testFolderDropEligibilityLimitsSharedAndSpecialChats() throws {
        let peer = EnginePeer(user()), others = [user(101).id, user(102).id]
        let community = EnginePeer(TelegramCommunity(id: EnginePeer.Id(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(200)), accessHash: nil, title: "C", photo: [], creationDate: 0, participationStatus: .member, flags: TelegramCommunityFlags(), collapsedInDialogs: nil, adminRights: nil, defaultBannedRights: nil))
        let secret = EnginePeer(user(300, namespace: Namespaces.Peer.SecretChat))

        let eligibility: [(ChatListFilter, EnginePeer, SearchPeerFolderState, Bool)] = [
            (folder(), peer, state(), true), (folder(included: [peer.id]), peer, state(), false), (folder(pinned: [peer.id]), peer, state(), false),
            (folder(categories: [.contacts]), peer, state(contact: true), false), (folder(categories: [.contacts]), peer, state(contact: false), true),
            (folder(categories: [.contacts], included: others, excluded: [peer.id]), peer, state(contact: true), true),
            (folder(shared: true), peer, state(), true), (folder(shared: true), community, state(), false), (folder(), community, state(), true),
            (.allChats, peer, state(groupId: Namespaces.PeerGroup.archive), true), (.allChats, peer, state(groupId: .root), false),
            (folder(), secret, state(), false), (.allChats, secret, state(groupId: Namespaces.PeerGroup.archive), false), (folder(), peer, state(groupId: nil), false),
        ]
        for (f, p, s, expected) in eligibility { XCTAssertEqual(chatListFolderDropIsEligible(f, peer: p, state: s), expected) }

        if case let .updated(d) = chatListFolderDropUpdate(folder(), peer: peer, state: state(), limit: 100) { XCTAssertEqual(d.includePeers.peers, [peer.id]) } else { XCTFail() }
        XCTAssertEqual(chatListFolderDropUpdate(folder(included: [peer.id]), peer: peer, state: state(), limit: 100), .unchanged)
        XCTAssertEqual(chatListFolderDropUpdate(folder(pinned: [peer.id]), peer: peer, state: state(), limit: 100), .unchanged)
        XCTAssertEqual(chatListFolderDropUpdate(folder(shared: true), peer: community, state: state(), limit: 100), .unchanged)
        XCTAssertEqual(chatListFolderDropUpdate(.allChats, peer: peer, state: state(groupId: Namespaces.PeerGroup.archive), limit: 100), .unchanged)

        if case let .updated(d) = chatListFolderDropUpdate(folder(categories: [.contacts], included: others, excluded: [peer.id]), peer: peer, state: state(contact: true), limit: 2) {
            XCTAssertEqual(d.includePeers.peers, others); XCTAssertTrue(d.excludePeers.isEmpty)
        } else { XCTFail() }
        XCTAssertEqual(chatListFolderDropUpdate(folder(included: others), peer: peer, state: state(), limit: 2), .includeLimitReached)
        XCTAssertEqual(chatListFolderDropUpdate(folder(included: [others[0]], pinned: [others[1]]), peer: peer, state: state(), limit: 2), .includeLimitReached)
        if case let .updated(d) = chatListFolderDropUpdate(folder(included: others), peer: peer, state: state(), limit: 3) { XCTAssertEqual(Set(d.includePeers.peers), Set(others + [peer.id])) } else { XCTFail() }
        if case let .updated(d) = chatListFolderDropUpdate(folder(shared: true), peer: peer, state: state(), limit: 100) { XCTAssertTrue(d.isShared && d.includePeers.peers == [peer.id]) } else { XCTFail() }
    }

    func testReorderablePinnedRowsAndDragStartGuards() throws {
        let document = try LoomCompiler.compile("""
        ScrollView { List(spacing: 0) {
            for row in ["a", "b"] key row { HStack { Rect().frame(width: 50, height: 50).id("avatar-" + row) }.frame(height: 60).fillWidth().id(row).moveDisabled(row == "b") }.onMove { emit("reorder", from, to) }
            for row in ["c"] key row { HStack { Rect().frame(width: 50, height: 50).id("avatar-" + row) }.frame(height: 60).fillWidth().id(row) }
        } }
        """)
        let view = LoomView(document: document, frame: CGRect(x: 0, y: 0, width: 200, height: 200)); view.updateNow()
        func movable(_ id: String) throws -> Bool { view.showsRustRows ? try XCTUnwrap(view.displayedPart(id: id)).movable : ChatListFolderDrag.isReorderableRow(containing: try XCTUnwrap(view.element(id: id))) }
        XCTAssertTrue(try movable("avatar-a"))
        XCTAssertFalse(try movable("avatar-b")); XCTAssertFalse(try movable("avatar-c"))

        let items = ChatListLoomBench.sampleItems(ChatListLoomBench.sampleUsers(4), base: 1_700_000_000), first = items[0]
        let plain = ChatListLoomBench.sampleEntry(first, index: 3, mix: "")
        XCTAssertEqual(chatListFolderDragPeer(plain, savedMessages: false, isFrozen: false)?.id, first.renderedPeer.peerId)
        XCTAssertNil(chatListFolderDragPeer(plain, savedMessages: true, isFrozen: false))
        XCTAssertNil(chatListFolderDragPeer(plain, savedMessages: false, isFrozen: true))
        XCTAssertNil(chatListFolderDragPeer(ChatListLoomBench.sampleEntry(first, index: 0, mix: "ads"), savedMessages: false, isFrozen: false))
        XCTAssertNil(chatListFolderDragPeer(ChatListLoomBench.sampleEntry(first, index: 3, mix: "hidden"), savedMessages: false, isFrozen: false))
        let topic = try XCTUnwrap(ChatListLoomBench.sampleItems(ChatListLoomBench.sampleUsers(2), base: 1_700_000_000, mix: "topics").first)
        XCTAssertNil(chatListFolderDragPeer(ChatListLoomBench.sampleEntry(topic, index: 0, mix: ""), savedMessages: false, isFrozen: false))
        XCTAssertNil(chatListFolderDragPeer(try XCTUnwrap(ChatListLoomBench.sampleArchive(items, mix: "archive")), savedMessages: false, isFrozen: false))
    }
}
