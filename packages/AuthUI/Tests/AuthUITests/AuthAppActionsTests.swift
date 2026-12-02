import XCTest
import TGUIKit
import TelegramContext
import TelegramCore
@testable import AuthUI

final class AuthAppActionsTests: XCTestCase {
    override func tearDown() {
        AppActions.unregister(.authMakeChatController)
        AppActions.unregister(.authMakeAccountMenuItem)
        super.tearDown()
    }

    func testAuthAppActionsRegisterByTypedKey() {
        XCTAssertEqual(AppAction<ChatLocation, ViewController>.authMakeChatController.name, "auth.makeChatController")
        XCTAssertEqual(AppAction<(AccountWithInfo, Bool, (() -> Void)?), ContextMenuItem>.authMakeAccountMenuItem.name, "auth.makeAccountMenuItem")
        AppActions.register(.authMakeChatController) { _, _ in ViewController() }
        AppActions.register(.authMakeAccountMenuItem) { _, input in ContextMenuItem("", handler: input.2) }
        XCTAssertTrue(AppActions.isRegistered(.authMakeChatController))
        XCTAssertTrue(AppActions.isRegistered(.authMakeAccountMenuItem))
    }
}
