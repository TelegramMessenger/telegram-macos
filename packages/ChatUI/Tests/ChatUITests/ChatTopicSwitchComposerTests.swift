import XCTest
import TelegramCore
import ChatHistoryModel
import InputView
@testable import ChatUI

final class ChatTopicSwitchComposerTests: XCTestCase {
    private let forumId = EnginePeer.Id(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(9))

    private func message(_ id: Int32, thread: Int64 = 1) -> EngineRawMessage {
        makeChatTestMessage(stableId: UInt32(id), id: .init(peerId: forumId, namespace: Namespaces.Message.Cloud, id: id), threadId: thread, timestamp: 0, text: "Text")
    }

    private func topicA() -> ChatInterfaceState {
        return ChatInterfaceState()
            .withUpdatedInputState(ChatTextInputState(inputText: "Draft for topic A"))
            .withUpdatedReplyMessageId(EngineMessageReplySubject(messageId: message(5).id, quote: nil, innerSubject: nil))
            .withEditMessage(message(6))
    }

    func testSwitchingToATopicWithoutDraftClearsTheComposer() {
        let result = composerAfterTopicSwitch(current: topicA(), stored: nil, carriesComposer: false)
        XCTAssertEqual(result, ChatInterfaceState())
    }

    func testSwitchingTopicsRestoresTheNewTopicsOwnDraft() {
        let stored = ChatInterfaceState().withUpdatedInputState(ChatTextInputState(inputText: "Draft for topic B"))
        XCTAssertEqual(composerAfterTopicSwitch(current: topicA(), stored: stored, carriesComposer: false), stored)
    }

    func testSwitchingTopicsRestoresTheNewTopicsOwnDraftAndEdit() {
        let stored = ChatInterfaceState().withUpdatedInputState(ChatTextInputState(inputText: "Draft for topic B")).withEditMessage(message(7, thread: 2))
        let result = composerAfterTopicSwitch(current: topicA(), stored: stored, carriesComposer: false)
        XCTAssertEqual(result, stored)
        XCTAssertEqual(result.editState?.message.threadId, 2)
    }

    func testMovingIntoTheTopicJustCreatedKeepsTheComposer() {
        let current = topicA()
        let result = composerAfterTopicSwitch(current: current, stored: nil, carriesComposer: true)
        XCTAssertEqual(result, current)
    }
}
