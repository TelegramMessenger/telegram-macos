import AppKit
import Postbox
import TelegramCore
import LoomAppKit; import Colors
import XCTest
@testable import ChatUI

extension ChatHistoryMediaModeTests {
    func testAChatControllerReleasedBeforeItsViewLoadsDeallocatesWithoutLoadingTheView() throws {
        let context = try sharedCardAccount()
        let peerId = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(2))
        weak var released: ChatController<MediaModeTestContext>?
        autoreleasepool {
            let controller = ChatController.makePage(context: context, chatLocation: .peer(peerId))
            released = ChatController<MediaModeTestContext>.binding(controller)
            XCTAssertNotNil(released)
            XCTAssertFalse(controller.isLoaded())
        }
        let deadline = Date().addingTimeInterval(3)
        while released != nil, Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }
        XCTAssertNil(released)
    }
}
