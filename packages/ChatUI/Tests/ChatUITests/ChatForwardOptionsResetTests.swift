import XCTest
import Postbox
import TelegramCore
import ChatHistoryModel

final class ChatForwardOptionsResetTests: XCTestCase {
    private let source = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(3))

    private func forwarding(hideNames: Bool, hideCaptions: Bool) -> ChatInterfaceState {
        return ChatInterfaceState()
            .withUpdatedForwardMessageIds([MessageId(peerId: source, namespace: Namespaces.Message.Cloud, id: 1)])
            .withUpdatedHideSendersName(hideNames, saveTempValue: false)
            .withUpdatedHideCaption(hideCaptions)
    }

    func testDismissingAForwardResetsItsOptions() {
        let state = forwarding(hideNames: true, hideCaptions: true).withoutForwardMessages()
        XCTAssertTrue(state.forwardMessageIds.isEmpty)
        XCTAssertFalse(state.hideSendersName)
        XCTAssertFalse(state.hideCaptions)
    }

    func testOptionsStayWhileTheForwardIsAttached() {
        let state = forwarding(hideNames: true, hideCaptions: true)
        XCTAssertTrue(state.hideSendersName)
        XCTAssertTrue(state.hideCaptions)
    }
}
