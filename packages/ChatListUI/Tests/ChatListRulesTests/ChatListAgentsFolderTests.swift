import Postbox
import TelegramCore
import XCTest
@testable import ChatListRules

final class ChatListAgentsFolderTests: XCTestCase {
    private let folder = ChatListFilter.filter(id: 4, title: ChatFolderTitle(text: "Work", entities: [], enableAnimations: false), emoticon: nil, data: ChatListFilterData(isShared: false, hasSharedLinks: false, categories: [], excludeMuted: false, excludeRead: false, excludeArchived: false, includePeers: ChatListFilterIncludePeers(), excludePeers: [], color: nil))

    func testTheAgentsTabIsLastAndAppearsOnce() {
        let agents = ChatListAgentsFolder.filter
        XCTAssertEqual(ChatListAgentsFolder.tabs([], hasAgents: true), [.allChats, agents])
        XCTAssertEqual(ChatListAgentsFolder.tabs([folder, .allChats, agents], hasAgents: true), [folder, .allChats, agents])
        XCTAssertEqual(ChatListAgentsFolder.tabs([.allChats, agents, folder], hasAgents: false), [.allChats, folder])
        XCTAssertTrue(ChatListAgentsFolder.showsAgents(in: .allChats) && ChatListAgentsFolder.showsAgents(in: agents))
        XCTAssertFalse(ChatListAgentsFolder.showsAgents(in: folder))
    }

    func testPinnedAgentsComeFirstInTheirOrder() {
        let peerId = sampleUser(1, name: "Agent").id
        func index(_ id: Int32, timestamp: Int32, pinned: Int32?) -> ChatListIndex { ChatListAgentsFolder.index(peerId: peerId, id: id, timestamp: timestamp, pinned: pinned) }
        let old = index(1, timestamp: 100, pinned: nil), new = index(2, timestamp: 200, pinned: nil)
        let low = index(3, timestamp: 10, pinned: 1), high = index(4, timestamp: 5, pinned: 2)
        XCTAssertEqual([low, new, high, old].sorted(), [old, new, low, high])
    }

    func testAPreviewMessageIsIncomingAndEmptyTextIsSkipped() throws {
        let peer = sampleUser(1, name: "Agent")
        let message = try XCTUnwrap(ChatListSyntheticPreview.messages(peer: peer, text: "Done", id: 7, timestamp: 50).first)
        XCTAssertEqual(message.id, MessageId(peerId: peer.id, namespace: Namespaces.Message.Local, id: 7))
        XCTAssertTrue(message.flags.contains(.Incoming) && message.author?.id == peer.id && message.peers[peer.id] != nil)
        XCTAssertTrue(ChatListSyntheticPreview.messages(peer: peer, text: "", timestamp: 50).isEmpty)
        XCTAssertEqual(ChatListSyntheticPreview.messages(peer: peer, text: "", timestamp: 50, allowEmpty: true).count, 1)
        XCTAssertNil(ChatListSyntheticPreview.readState(unread: 0))
        XCTAssertEqual(ChatListSyntheticPreview.readState(unread: 3)?.count, 3)
    }
}
