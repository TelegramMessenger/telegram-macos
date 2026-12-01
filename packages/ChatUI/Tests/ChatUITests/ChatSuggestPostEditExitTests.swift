import XCTest
import Postbox
import TelegramCore
import ChatHistoryModel

final class ChatSuggestPostEditExitTests: XCTestCase {
    private let channelId = PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(5))

    private func post() -> Message {
        return Message(stableId: 1, stableVersion: 0, id: MessageId(peerId: channelId, namespace: Namespaces.Message.Cloud, id: 10), globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: 0, flags: [.Incoming], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: nil, text: "Post", attributes: [], media: [], peers: SimpleDictionary(), associatedMessages: SimpleDictionary(), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
    }

    private func editing(mode: ChatInterfaceState.ChannelSuggestPost.Mode) -> ChatInterfaceState {
        let message = post()
        return ChatInterfaceState()
            .withEditMessage(message)
            .withUpdatedSuggestPost(.init(amount: nil, date: 100, mode: mode))
    }

    func testCancellingSuggestChangesLeavesSuggestMode() {
        let state = editing(mode: .suggest(post().id)).withoutEditMessage()
        XCTAssertNil(state.editState)
        XCTAssertNil(state.suggestPost)
    }

    func testCancellingEditOfOwnSuggestedPostLeavesSuggestMode() {
        let state = editing(mode: .edit(post().id)).withoutEditMessage()
        XCTAssertNil(state.editState)
        XCTAssertNil(state.suggestPost)
    }

    func testLeavingEditKeepsANewSuggestedPostDraft() {
        let state = editing(mode: .new).withoutEditMessage()
        XCTAssertNil(state.editState)
        XCTAssertEqual(state.suggestPost?.mode, .new)
        XCTAssertEqual(state.suggestPost?.date, 100)
    }
}
