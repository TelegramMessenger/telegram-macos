import Foundation; import InputDataUI
import Postbox
import TelegramCore
import LoomCore; import LoomUI; import PlatformServices; import LoomSignalBridge; import Colors
import XCTest
@testable import ChatUI

extension ChatHistoryMediaModeTests {
    func testAChatControllerReleasedBeforeItsViewLoadsDeallocatesWithoutLoadingTheView() throws {
        let context = try sharedCardAccount()
        let peerId = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(2))
        weak var released: ChatController<MediaModeTestContext>?
        autoreleasepool {
            let controller = LoomScreens.controller("chat.screen", environment: context.chatEnvironment, account: context, state: ["peerId": .int(Int(peerId.toInt64()))]) as! LoomScreenController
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
