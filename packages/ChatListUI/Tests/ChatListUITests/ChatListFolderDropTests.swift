import XCTest
import TelegramCore
import LoomCore
import LoomCompiler
import LoomUI
@testable import ChatListUI

final class ChatListFolderDropTests: XCTestCase {
    func testFolderDropEligibilityLimitsSharedAndSpecialChats() throws {
        let peer = EnginePeer(folderPeer(name: "Drop")), others = [folderPeer(101, name: "Drop").id, folderPeer(102, name: "Drop").id]
        let community = EnginePeer(TelegramCommunity(id: EnginePeer.Id(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(200)), accessHash: nil, title: "C", photo: [], creationDate: 0, participationStatus: .member, flags: TelegramCommunityFlags(), collapsedInDialogs: nil, adminRights: nil, defaultBannedRights: nil))
        let secret = EnginePeer(folderPeer(300, namespace: Namespaces.Peer.SecretChat, name: "Drop"))

        let eligibility: [(ChatListFilter, EnginePeer, SearchPeerFolderState, Bool)] = [
            (folder(7), peer, folderState(), true), (folder(7, included: [peer.id]), peer, folderState(), false), (folder(7, pinned: [peer.id]), peer, folderState(), false),
            (folder(7, categories: [.contacts]), peer, folderState(contact: true), false), (folder(7, categories: [.contacts]), peer, folderState(contact: false), true),
            (folder(7, categories: [.contacts], included: others, excluded: [peer.id]), peer, folderState(contact: true), true),
            (folder(7, shared: true, hasSharedLinks: true), peer, folderState(), true), (folder(7, shared: true, hasSharedLinks: true), community, folderState(), false), (folder(7), community, folderState(), true),
            (.allChats, peer, folderState(groupId: Namespaces.PeerGroup.archive), true), (.allChats, peer, folderState(groupId: .root), false),
            (folder(7), secret, folderState(), false), (.allChats, secret, folderState(groupId: Namespaces.PeerGroup.archive), false), (folder(7), peer, folderState(groupId: nil), false),
        ]
        for (f, p, s, expected) in eligibility { XCTAssertEqual(chatListFolderDropIsEligible(f, peer: p, state: s), expected) }

        if case let .updated(d) = chatListFolderDropUpdate(folder(7), peer: peer, state: folderState(), limit: 100) { XCTAssertEqual(d.includePeers.peers, [peer.id]) } else { XCTFail() }
        XCTAssertEqual(chatListFolderDropUpdate(folder(7, included: [peer.id]), peer: peer, state: folderState(), limit: 100), .unchanged)
        XCTAssertEqual(chatListFolderDropUpdate(folder(7, pinned: [peer.id]), peer: peer, state: folderState(), limit: 100), .unchanged)
        XCTAssertEqual(chatListFolderDropUpdate(folder(7, shared: true, hasSharedLinks: true), peer: community, state: folderState(), limit: 100), .unchanged)
        XCTAssertEqual(chatListFolderDropUpdate(.allChats, peer: peer, state: folderState(groupId: Namespaces.PeerGroup.archive), limit: 100), .unchanged)

        if case let .updated(d) = chatListFolderDropUpdate(folder(7, categories: [.contacts], included: others, excluded: [peer.id]), peer: peer, state: folderState(contact: true), limit: 2) {
            XCTAssertEqual(d.includePeers.peers, others); XCTAssertTrue(d.excludePeers.isEmpty)
        } else { XCTFail() }
        XCTAssertEqual(chatListFolderDropUpdate(folder(7, included: others), peer: peer, state: folderState(), limit: 2), .includeLimitReached)
        XCTAssertEqual(chatListFolderDropUpdate(folder(7, included: [others[0]], pinned: [others[1]]), peer: peer, state: folderState(), limit: 2), .includeLimitReached)
        if case let .updated(d) = chatListFolderDropUpdate(folder(7, included: others), peer: peer, state: folderState(), limit: 3) { XCTAssertEqual(Set(d.includePeers.peers), Set(others + [peer.id])) } else { XCTFail() }
        if case let .updated(d) = chatListFolderDropUpdate(folder(7, shared: true, hasSharedLinks: true), peer: peer, state: folderState(), limit: 100) { XCTAssertTrue(d.isShared && d.includePeers.peers == [peer.id]) } else { XCTFail() }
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
