import XCTest
import Postbox
import TelegramCore
import LoomCore
import LoomCompiler
import LoomUI
@testable import ChatListUI

final class ChatListFolderDropTests: XCTestCase {
    private func user(_ id: Int64 = 100, namespace: PeerId.Namespace = Namespaces.Peer.CloudUser) -> TelegramUser {
        return TelegramUser(id: PeerId(namespace: namespace, id: ._internalFromInt64Value(id)), accessHash: nil, firstName: "Drop peer", lastName: nil, username: nil, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
    }

    private func community(_ id: Int64 = 200) -> TelegramCommunity {
        return TelegramCommunity(id: PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(id)), accessHash: nil, title: "Community", photo: [], creationDate: 0, participationStatus: .member, flags: TelegramCommunityFlags(), collapsedInDialogs: nil, adminRights: nil, defaultBannedRights: nil)
    }

    private func state(groupId: PeerGroupId? = .root, contact: Bool = false) -> SearchPeerFolderState {
        return SearchPeerFolderState(groupId: groupId, isMuted: false, isUnread: false, isContact: contact, hasUnreadMention: false, communityCategories: [:])
    }

    private func folder(categories: ChatListFilterPeerCategories = [], included: [PeerId] = [], excluded: [PeerId] = [], pinned: [PeerId] = [], shared: Bool = false) -> ChatListFilter {
        var peers = ChatListFilterIncludePeers()
        peers.setPeers(included)
        for id in pinned {
            _ = peers.addPinnedPeer(id)
        }
        let data = ChatListFilterData(isShared: shared, hasSharedLinks: shared, categories: categories, excludeMuted: false, excludeRead: false, excludeArchived: false, includePeers: peers, excludePeers: excluded, color: nil)
        return .filter(id: 7, title: ChatFolderTitle(text: "Work", entities: [], enableAnimations: false), emoticon: nil, data: data)
    }

    func testFolderAcceptsOnlyAChatItDoesNotAlreadyShow() throws {
        let peer = user()
        let empty = folder()
        XCTAssertTrue(chatListFolderDropIsEligible(empty, peer: peer, state: state()))
        guard case let .updated(data) = chatListFolderDropUpdate(empty, peer: peer, state: state(), limit: 100) else {
            return XCTFail("An empty folder takes the dropped chat")
        }
        XCTAssertEqual(data.includePeers.peers, [peer.id])
        XCTAssertTrue(data.excludePeers.isEmpty)

        let explicit = folder(included: [peer.id])
        XCTAssertFalse(chatListFolderDropIsEligible(explicit, peer: peer, state: state()))
        XCTAssertEqual(chatListFolderDropUpdate(explicit, peer: peer, state: state(), limit: 100), .unchanged)

        let pinned = folder(pinned: [peer.id])
        XCTAssertFalse(chatListFolderDropIsEligible(pinned, peer: peer, state: state()))
        XCTAssertEqual(chatListFolderDropUpdate(pinned, peer: peer, state: state(), limit: 100), .unchanged)

        let rule = folder(categories: [.contacts])
        XCTAssertFalse(chatListFolderDropIsEligible(rule, peer: peer, state: state(contact: true)))
        XCTAssertTrue(chatListFolderDropIsEligible(rule, peer: peer, state: state(contact: false)))
    }

    func testDroppingAnExcludedChatLiftsTheExclusionWithoutTakingASlot() throws {
        let peer = user()
        let others = [user(101).id, user(102).id]
        let current = folder(categories: [.contacts], included: others, excluded: [peer.id])
        XCTAssertTrue(chatListFolderDropIsEligible(current, peer: peer, state: state(contact: true)))
        guard case let .updated(data) = chatListFolderDropUpdate(current, peer: peer, state: state(contact: true), limit: 2) else {
            return XCTFail("Lifting an exclusion must work even with a full include list")
        }
        XCTAssertEqual(data.includePeers.peers, others)
        XCTAssertTrue(data.excludePeers.isEmpty)
    }

    func testFullFolderReportsTheChatLimitAndKeepsItsChats() throws {
        let peer = user()
        let others = [user(101).id, user(102).id]
        let full = folder(included: others)
        XCTAssertTrue(chatListFolderDropIsEligible(full, peer: peer, state: state()))
        XCTAssertEqual(chatListFolderDropUpdate(full, peer: peer, state: state(), limit: 2), .includeLimitReached)
        XCTAssertEqual(try XCTUnwrap(full.data).includePeers.peers, others)
        guard case let .updated(data) = chatListFolderDropUpdate(full, peer: peer, state: state(), limit: 3) else {
            return XCTFail("A higher limit leaves room for the chat")
        }
        XCTAssertEqual(Set(data.includePeers.peers), Set(others + [peer.id]))

        let pinnedFull = folder(included: [others[0]], pinned: [others[1]])
        XCTAssertEqual(chatListFolderDropUpdate(pinnedFull, peer: peer, state: state(), limit: 2), .includeLimitReached)
    }

    func testSharedFolderTakesChatsButNotCommunities() throws {
        let peer = user()
        let shared = folder(shared: true)
        XCTAssertTrue(chatListFolderDropIsEligible(shared, peer: peer, state: state()))
        guard case let .updated(data) = chatListFolderDropUpdate(shared, peer: peer, state: state(), limit: 100) else {
            return XCTFail("A shared folder takes an ordinary chat")
        }
        XCTAssertTrue(data.isShared)
        XCTAssertEqual(data.includePeers.peers, [peer.id])
        XCTAssertTrue(data.excludePeers.isEmpty)

        let group = community()
        XCTAssertFalse(chatListFolderDropIsEligible(shared, peer: group, state: state()))
        XCTAssertEqual(chatListFolderDropUpdate(shared, peer: group, state: state(), limit: 100), .unchanged)
        XCTAssertTrue(chatListFolderDropIsEligible(folder(), peer: group, state: state()))
    }

    func testAllChatsTakesOnlyArchivedChats() {
        let peer = user()
        XCTAssertTrue(chatListFolderDropIsEligible(.allChats, peer: peer, state: state(groupId: Namespaces.PeerGroup.archive)))
        XCTAssertFalse(chatListFolderDropIsEligible(.allChats, peer: peer, state: state(groupId: .root)))
        XCTAssertEqual(chatListFolderDropUpdate(.allChats, peer: peer, state: state(groupId: Namespaces.PeerGroup.archive), limit: 100), .unchanged)
    }

    func testSecretChatsAndChatsOutsideTheListAreRejected() {
        let secret = user(300, namespace: Namespaces.Peer.SecretChat)
        XCTAssertFalse(chatListFolderDropIsEligible(folder(), peer: secret, state: state()))
        XCTAssertFalse(chatListFolderDropIsEligible(.allChats, peer: secret, state: state(groupId: Namespaces.PeerGroup.archive)))
        XCTAssertFalse(chatListFolderDropIsEligible(folder(), peer: user(), state: state(groupId: nil)))
    }

    func testReorderablePinnedRowsAreRecognisedSoCompactListsKeepReordering() throws {
        let document = try LoomCompiler.compile("""
        state rows = ["a", "b"]
        state other = ["c"]
        ScrollView {
            List(spacing: 0) {
                for row in rows key row {
                    HStack { Rect().frame(width: 50, height: 50).id("avatar-" + row) }.frame(height: 60).fillWidth().id(row).moveDisabled(row == "b")
                }.onMove { emit("reorder", from, to) }
                for row in other key row {
                    HStack { Rect().frame(width: 50, height: 50).id("avatar-" + row) }.frame(height: 60).fillWidth().id(row)
                }
            }
        }
        """)
        let view = LoomView(document: document, frame: CGRect(x: 0, y: 0, width: 200, height: 200))
        view.updateNow()
        XCTAssertTrue(ChatListFolderDrag.isReorderableRow(containing: try XCTUnwrap(view.element(id: "avatar-a"))))
        XCTAssertFalse(ChatListFolderDrag.isReorderableRow(containing: try XCTUnwrap(view.element(id: "avatar-b"))))
        XCTAssertFalse(ChatListFolderDrag.isReorderableRow(containing: try XCTUnwrap(view.element(id: "avatar-c"))))
    }

    func testDragStartsOnlyFromOrdinaryChatRows() throws {
        let items = ChatListLoomBench.sampleItems(ChatListLoomBench.sampleUsers(4), base: 1_700_000_000)
        let first = try XCTUnwrap(items.first)
        let plain = ChatListLoomBench.sampleEntry(first, index: 3, mix: "")
        XCTAssertEqual(chatListFolderDragPeer(plain, savedMessages: false, isFrozen: false)?.id, first.renderedPeer.peerId)
        XCTAssertNil(chatListFolderDragPeer(plain, savedMessages: true, isFrozen: false))
        XCTAssertNil(chatListFolderDragPeer(plain, savedMessages: false, isFrozen: true))
        XCTAssertNil(chatListFolderDragPeer(ChatListLoomBench.sampleEntry(first, index: 0, mix: "ads"), savedMessages: false, isFrozen: false))
        XCTAssertNil(chatListFolderDragPeer(ChatListLoomBench.sampleEntry(first, index: 3, mix: "hidden"), savedMessages: false, isFrozen: false))
        let topic = try XCTUnwrap(ChatListLoomBench.sampleItems(ChatListLoomBench.sampleUsers(2), base: 1_700_000_000, mix: "topics").first)
        XCTAssertNil(chatListFolderDragPeer(ChatListLoomBench.sampleEntry(topic, index: 0, mix: ""), savedMessages: false, isFrozen: false))
        let archive = try XCTUnwrap(ChatListLoomBench.sampleArchive(items, mix: "archive"))
        XCTAssertNil(chatListFolderDragPeer(archive, savedMessages: false, isFrozen: false))
    }
}
