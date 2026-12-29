import XCTest
import TelegramCore
import ChatHistoryModel

final class ChatSuggestPostEditExitTests: XCTestCase {
    private let channelId = EnginePeer.Id(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(5))

    private func post() -> EngineRawMessage {
        return EngineRawMessage(stableId: 1, stableVersion: 0, id: EngineMessage.Id(peerId: channelId, namespace: Namespaces.Message.Cloud, id: 10), globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: 0, flags: [.Incoming], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: nil, text: "Post", attributes: [], media: [], peers: EngineSimpleDictionary(), associatedMessages: EngineSimpleDictionary(), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
    }

    private func editing(mode: ChatInterfaceState.ChannelSuggestPost.Mode) -> ChatInterfaceState {
        let message = post()
        return ChatInterfaceState()
            .withEditMessage(message)
            .withUpdatedSuggestPost(.init(amount: nil, date: 100, mode: mode))
    }

    func testCancellingAnEditOfASuggestedPostLeavesSuggestMode() {
        for mode in [.suggest(post().id), .edit(post().id)] as [ChatInterfaceState.ChannelSuggestPost.Mode] {
            let state = editing(mode: mode).withoutEditMessage()
            XCTAssertNil(state.editState)
            XCTAssertNil(state.suggestPost)
        }
    }

    func testLeavingEditKeepsANewSuggestedPostDraft() {
        let state = editing(mode: .new).withoutEditMessage()
        XCTAssertNil(state.editState)
        XCTAssertEqual(state.suggestPost?.mode, .new)
        XCTAssertEqual(state.suggestPost?.date, 100)
    }
}
