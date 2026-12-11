import XCTest
import ChatModeTypes
import TGUIKit
import TelegramContext
import TelegramCore
@testable import ShareUI

final class ShareAppActionsTests: XCTestCase {
    override func tearDown() {
        AppActions.unregister(.shareMakeChatController)
        AppActions.unregister(.shareMakeChatAdditionController)
        super.tearDown()
    }

    func testShareAppActionsRegisterByTypedKey() {
        XCTAssertEqual(AppAction<(ChatLocation, ChatInitialAction?), ViewController>.shareMakeChatController.name, "share.makeChatController")
        XCTAssertEqual(AppAction<(ChatLocation, ChatInitialAction?), ViewController>.shareMakeChatAdditionController.name, "share.makeChatAdditionController")
    }
}
