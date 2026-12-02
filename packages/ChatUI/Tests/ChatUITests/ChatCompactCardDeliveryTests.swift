import Postbox
import TelegramCore
import XCTest
@testable import ChatUI

final class ChatCompactCardDeliveryTests: XCTestCase {
    private let chatId = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(1))

    func testAnUnsentOutgoingCardIsSending() {
        let state = ChatCompactChrome.Delivery.state([message(.Unsent)], updating: false)
        XCTAssertTrue(state.sending)
        XCTAssertFalse(state.failed)
    }

    func testAFailedOutgoingCardIsFailedAndNotSending() {
        let state = ChatCompactChrome.Delivery.state([message([.Failed, .Unsent])], updating: false)
        XCTAssertFalse(state.sending)
        XCTAssertTrue(state.failed)
    }

    func testADeliveredCardIsNeitherSendingNorFailed() {
        let state = ChatCompactChrome.Delivery.state([message([])], updating: false)
        XCTAssertFalse(state.sending)
        XCTAssertFalse(state.failed)
    }

    private func message(_ flags: MessageFlags) -> Message {
        let contact = TelegramMediaContact(firstName: "Ada", lastName: "Lovelace", phoneNumber: "+15550100", peerId: nil, vCardData: nil)
        return Message(stableId: 1, stableVersion: 0, id: MessageId(peerId: chatId, namespace: Namespaces.Message.Local, id: 1),
                       globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: 1, flags: flags, tags: [],
                       globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: nil, text: "", attributes: [], media: [contact],
                       peers: SimpleDictionary(), associatedMessages: SimpleDictionary(), associatedMessageIds: [], associatedMedia: [:],
                       associatedThreadInfo: nil, associatedStories: [:])
    }
}
