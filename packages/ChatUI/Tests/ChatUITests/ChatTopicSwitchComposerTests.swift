import XCTest
import TelegramCore
import ChatHistoryModel
import InputView
@testable import ChatUI

final class ChatTopicSwitchComposerTests: XCTestCase {
    private let forumId = EnginePeer.Id(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(9))

    private func message(_ id: Int32, thread: Int64 = 1) -> EngineRawMessage {
        return EngineRawMessage(stableId: UInt32(id), stableVersion: 0, id: EngineMessage.Id(peerId: forumId, namespace: Namespaces.Message.Cloud, id: id), globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: thread, timestamp: 0, flags: [], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: nil, text: "Text", attributes: [], media: [], peers: EngineSimpleDictionary(), associatedMessages: EngineSimpleDictionary(), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
    }

    private func topicA() -> ChatInterfaceState {
        return ChatInterfaceState().withUpdatedInputState(ChatTextInputState(inputText: "Draft for topic A"))
            .withUpdatedReplyMessageId(EngineMessageReplySubject(messageId: message(5).id, quote: nil, innerSubject: nil))
            .withEditMessage(message(6))
    }

    func testSwitchingToATopicWithoutDraftClearsTheComposer() {
        let result = composerAfterTopicSwitch(current: topicA(), stored: nil, carriesComposer: false)
        XCTAssertEqual(result, ChatInterfaceState())
    }

    func testSwitchingTopicsRestoresTheNewTopicsOwnDraftAndEdit() {
        let stored = ChatInterfaceState().withUpdatedInputState(ChatTextInputState(inputText: "Draft for topic B")).withEditMessage(message(7, thread: 2))
        let result = composerAfterTopicSwitch(current: topicA(), stored: stored, carriesComposer: false)
        XCTAssertEqual(result.inputState.inputText, "Draft for topic B")
        XCTAssertNil(result.replyMessageId)
        XCTAssertEqual(result.editState?.message.id, message(7).id)
        XCTAssertEqual(result.editState?.message.threadId, 2)
    }

    func testMovingIntoTheTopicJustCreatedKeepsTheComposer() {
        let current = topicA()
        XCTAssertEqual(composerAfterTopicSwitch(current: current, stored: nil, carriesComposer: true), current)
    }
}
