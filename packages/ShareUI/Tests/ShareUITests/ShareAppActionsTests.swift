import XCTest
import ChatModeTypes
import ChatUI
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
        XCTAssertEqual(AppAction<(ChatLocation, ChatInitialAction?), ChatInterfaceController>.shareMakeChatController.name, "share.makeChatController")
        XCTAssertEqual(AppAction<(ChatLocation, ChatInitialAction?), ChatInterfaceController>.shareMakeChatAdditionController.name, "share.makeChatAdditionController")
    }
}
