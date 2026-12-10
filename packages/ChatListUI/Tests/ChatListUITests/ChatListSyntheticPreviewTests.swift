import XCTest
import ChatHistoryModel
import Postbox
import TelegramCore
@testable import ChatListUI

final class ChatListSyntheticPreviewTests: XCTestCase {
    private func makePeer(id: Int64 = 101) -> EnginePeer {
        EnginePeer(TelegramUser(
            id: PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(id)),
            accessHash: nil,
            firstName: "Synth",
            lastName: "Peer",
            username: nil,
            phone: nil,
            photo: [],
            botInfo: nil,
            restrictionInfo: nil,
            flags: [],
            emojiStatus: nil,
            usernames: [],
            storiesHidden: nil,
            nameColor: nil,
            backgroundEmojiId: nil,
            profileColor: nil,
            profileBackgroundEmojiId: nil,
            subscriberCount: nil,
            verificationIconFileId: nil
        ))
    }

    func testReadStateCountersForAIChatAndAssistant() throws {
        let peer = makePeer()

        let aiZero = ChatListAIChatItem(id: 5, peer: peer, title: "Bot", preview: "Hi", timestamp: 1_700_000_000, unread: 0)
        XCTAssertNil(AIChatListRowItem.readState(aiZero))
        let aiNeg = ChatListAIChatItem(id: 5, peer: peer, title: "Bot", preview: "Hi", timestamp: 1_700_000_000, unread: -2)
        XCTAssertNil(AIChatListRowItem.readState(aiNeg))

        let aiPos = ChatListAIChatItem(id: 5, peer: peer, title: "Bot", preview: "Hi", timestamp: 1_700_000_000, unread: 7)
        let aiCounters = try XCTUnwrap(AIChatListRowItem.readState(aiPos))
        XCTAssertEqual(aiCounters.count, 7)
        XCTAssertFalse(aiCounters.markedUnread)
        XCTAssertFalse(aiCounters.isMuted)

        let assistantZero = ChatListAIAssistantItem(peer: peer, preview: "Hello", timestamp: 1_700_000_000, isOnline: true, unread: 0)
        XCTAssertNil(AIAssistantChatListRowItem.readState(assistantZero))
        let assistantNeg = ChatListAIAssistantItem(peer: peer, preview: "Hello", timestamp: 1_700_000_000, isOnline: true, unread: -1)
        XCTAssertNil(AIAssistantChatListRowItem.readState(assistantNeg))

        let assistantPos = ChatListAIAssistantItem(peer: peer, preview: "Hello", timestamp: 1_700_000_000, isOnline: true, unread: 4)
        let assistantCounters = try XCTUnwrap(AIAssistantChatListRowItem.readState(assistantPos))
        XCTAssertEqual(assistantCounters.count, 4)
        XCTAssertFalse(assistantCounters.markedUnread)
        XCTAssertFalse(assistantCounters.isMuted)
    }

    func testPreviewMessagesForAIChatAssistantAndHTMLDemo() throws {
        let peer = makePeer(id: 202)
        let ts: Int32 = 1_700_123_456

        let aiWithPreview = ChatListAIChatItem(id: 9, peer: peer, title: "Agent", preview: "Summary ready", timestamp: ts, unread: 1)
        let aiMessages = AIChatListRowItem.previewMessages(aiWithPreview)
        XCTAssertEqual(aiMessages.count, 1)
        let aiMessage = try XCTUnwrap(aiMessages.first)
        XCTAssertEqual(aiMessage.stableId, 10)
        XCTAssertEqual(aiMessage.stableVersion, 0)
        XCTAssertEqual(aiMessage.id, MessageId(peerId: peer.id, namespace: Namespaces.Message.Local, id: 10))
        XCTAssertEqual(aiMessage.timestamp, ts)
        XCTAssertEqual(aiMessage.flags, [.Incoming])
        XCTAssertEqual(aiMessage.author?.id, peer.id)
        XCTAssertEqual(aiMessage.peers[peer.id]?.id, peer.id)
        XCTAssertEqual(aiMessage.text, "Summary ready")

        let aiEmpty = ChatListAIChatItem(id: 0, peer: peer, title: "Agent", preview: "", timestamp: ts, unread: 0)
        let aiEmptyMessages = AIChatListRowItem.previewMessages(aiEmpty)
        XCTAssertEqual(aiEmptyMessages.count, 1)
        XCTAssertEqual(aiEmptyMessages.first?.stableId, 1)
        XCTAssertEqual(aiEmptyMessages.first?.id, MessageId(peerId: peer.id, namespace: Namespaces.Message.Local, id: 1))
        XCTAssertEqual(aiEmptyMessages.first?.text, "")

        let assistantEmpty = ChatListAIAssistantItem(peer: peer, preview: "", timestamp: ts, isOnline: false, unread: 0)
        XCTAssertTrue(AIAssistantChatListRowItem.previewMessages(assistantEmpty).isEmpty)

        let assistantFilled = ChatListAIAssistantItem(peer: peer, preview: "How can I help?", timestamp: ts, isOnline: true, unread: 0)
        let assistantMessages = AIAssistantChatListRowItem.previewMessages(assistantFilled)
        XCTAssertEqual(assistantMessages.count, 1)
        let assistantMessage = try XCTUnwrap(assistantMessages.first)
        XCTAssertEqual(assistantMessage.stableId, 1)
        XCTAssertEqual(assistantMessage.id, MessageId(peerId: peer.id, namespace: Namespaces.Message.Local, id: 1))
        XCTAssertEqual(assistantMessage.timestamp, ts)
        XCTAssertEqual(assistantMessage.flags, [.Incoming])
        XCTAssertEqual(assistantMessage.author?.id, peer.id)
        XCTAssertEqual(assistantMessage.peers[peer.id]?.id, peer.id)
        XCTAssertEqual(assistantMessage.text, "How can I help?")

        let previousDemoHooks = ChatHTMLDemoHooks.shared
        defer { ChatHTMLDemoHooks.install(previousDemoHooks) }
        ChatHTMLDemoHooks.install(ChatHTMLDemoHooks(
            chatIds: { ["demo-test"] },
            chatPreview: { id in
                id == "demo-test" ? ChatHTMLDemoPreview(id: id, peer: peer._asPeer(), previewText: "Widget preview") : nil
            }
        ))

        let demoId = try XCTUnwrap(ChatListLoomBench.htmlDemoIds.first)
        let synthesized = try XCTUnwrap(ChatListLoomRows.synthesized(.htmlDemo(0, demoId)))
        if case let .chat(item, _, _, _, _, _, _, _, _, _, _, _) = synthesized.entry {
            let demoMessage = try XCTUnwrap(item.messages.first?._asMessage())
            XCTAssertEqual(demoMessage.stableId, 1)
            XCTAssertEqual(demoMessage.id.namespace, Namespaces.Message.Local)
            XCTAssertEqual(demoMessage.id.id, 1)
            XCTAssertEqual(demoMessage.flags, [.Incoming])
            XCTAssertEqual(demoMessage.text, "Widget preview")
            XCTAssertEqual(demoMessage.author?.id, item.renderedPeer.peerId)
            XCTAssertEqual(demoMessage.peers[item.renderedPeer.peerId]?.id, item.renderedPeer.peerId)
            XCTAssertNil(item.readCounters)
        } else {
            XCTFail("Expected synthesized .chat entry for htmlDemo")
        }
    }

    func testSharedHelperDirectContracts() throws {
        let peer = makePeer(id: 303)._asPeer()
        XCTAssertNil(ChatListSyntheticPreview.readState(unread: 0))
        XCTAssertEqual(ChatListSyntheticPreview.readState(unread: 3)?.count, 3)
        XCTAssertTrue(ChatListSyntheticPreview.messages(peer: peer, text: "", timestamp: 100).isEmpty)
        let allowed = ChatListSyntheticPreview.messages(peer: peer, text: "", id: 5, timestamp: 100, allowEmpty: true)
        XCTAssertEqual(allowed.count, 1)
        let msg = try XCTUnwrap(allowed.first)
        XCTAssertEqual(msg.stableId, 5)
        XCTAssertEqual(msg.id, MessageId(peerId: peer.id, namespace: Namespaces.Message.Local, id: 5))
        XCTAssertEqual(msg.timestamp, 100)
        XCTAssertEqual(msg.text, "")
    }
}
