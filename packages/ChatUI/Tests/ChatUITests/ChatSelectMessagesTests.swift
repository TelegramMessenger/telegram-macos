import XCTest
import Postbox
import TelegramCore
import ChatModeTypes
@testable import ChatUI

final class ChatSelectMessagesTests: XCTestCase {
    private let peerId = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(7))

    private func state() -> ChatPresentationInterfaceState {
        ChatPresentationInterfaceState(chatLocation: .peer(peerId), chatMode: .history)
    }

    private func id(_ value: Int32) -> MessageId {
        MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: value)
    }

    func testSelectingAnAlbumStartsSelectionWithEveryMessage() {
        let result = state().withSelectedMessages([id(1), id(2)])
        XCTAssertTrue(result.isSelecting)
        XCTAssertEqual(result.selectionState?.selectedIds, [id(1), id(2)])
    }

    func testSelectingKeepsAlreadySelectedMessagesSelected() {
        let preselected = state().withSelectedMessages([id(1)])
        let result = preselected.withSelectedMessages([id(1), id(2)])
        XCTAssertEqual(result.selectionState?.selectedIds, [id(1), id(2)])
        XCTAssertEqual(result.withSelectedMessages([id(1), id(2)]).selectionState?.selectedIds, [id(1), id(2)])
    }

    func testSelectingASingleMessageSelectsOnlyIt() {
        let result = state().withSelectedMessages([id(5)])
        XCTAssertEqual(result.selectionState?.selectedIds, [id(5)])
    }

    private func message(_ value: Int32) -> Message {
        Message(stableId: UInt32(value), stableVersion: 0, id: id(value), globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: 0, flags: [], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: nil, text: "", attributes: [], media: [], peers: SimpleDictionary(), associatedMessages: SimpleDictionary(), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
    }

    func testClickOnATileSelectsOnlyThatTile() {
        let group = [message(1), message(2)]
        XCTAssertEqual(ChatMenuItemsData.selectTargets(message: group[0], group: group, useGroupIfNeeded: false), [id(1)])
    }

    func testClickOutsideTilesSelectsTheWholeAlbum() {
        let group = [message(1), message(2)]
        XCTAssertEqual(ChatMenuItemsData.selectTargets(message: group[1], group: group, useGroupIfNeeded: true), [id(1), id(2)])
    }

    func testNonAlbumMessageSelectsOnlyItself() {
        let single = message(5)
        XCTAssertEqual(ChatMenuItemsData.selectTargets(message: single, group: nil, useGroupIfNeeded: true), [id(5)])
        XCTAssertEqual(ChatMenuItemsData.selectTargets(message: single, group: [single], useGroupIfNeeded: true), [id(5)])
    }
}
