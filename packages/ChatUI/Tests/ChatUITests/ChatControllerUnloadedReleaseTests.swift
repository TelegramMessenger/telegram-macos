import AppKit
import Postbox
import TelegramCore
import TGUIKit
import XCTest
@testable import ChatUI

extension ChatHistoryMediaModeTests {
    func testAChatControllerReleasedBeforeItsViewLoadsDeallocatesWithoutLoadingTheView() throws {
        let context = try sharedCardAccount()
        let peerId = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(2))
        weak var released: ChatController<MediaModeTestContext>?
        autoreleasepool {
            let controller = ChatController(context: context, chatLocation: .peer(peerId))
            released = controller
            XCTAssertFalse(controller.isLoaded())
        }
        let deadline = Date().addingTimeInterval(3)
        while released != nil, Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }
        XCTAssertNil(released, "The chat controller must deallocate for this check to mean anything")
    }
}
