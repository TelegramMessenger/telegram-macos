import XCTest
import Postbox
import TGUIKit
import TelegramContext
import TelegramCore
import TelegramUtils
@testable import BoostUI

final class BoostAppActionsTests: XCTestCase {
    override func tearDown() {
        AppActions.unregister(.boostPremiumConfiguration)
        AppActions.unregister(.boostOpenChat)
        AppActions.unregister(.boostShareLink)
        AppActions.unregister(.boostOpenPeerInfo)
        AppActions.unregister(.boostMakeChatAdditionControllerWithFocus)
        super.tearDown()
    }

    func testBoostAppActionsRegisterByTypedKey() {
        XCTAssertEqual(AppAction<Void, any BoostPremiumConfiguration>.boostPremiumConfiguration.name, "boost.premiumConfiguration")
        XCTAssertEqual(AppAction<PeerId, Void>.boostOpenChat.name, "boost.openChat")
        XCTAssertEqual(AppAction<(String, Window), Void>.boostShareLink.name, "boost.shareLink")
        XCTAssertEqual(AppAction<(NavigationViewController, PeerId), Void>.boostOpenPeerInfo.name, "boost.openPeerInfo")
        XCTAssertEqual(AppAction<(ChatLocation, ChatFocusTarget?), ViewController>.boostMakeChatAdditionControllerWithFocus.name, "boost.makeChatAdditionControllerWithFocus")
        AppActions.register(.boostOpenChat) { _, _ in }
        AppActions.register(.boostShareLink) { _, _ in }
        AppActions.register(.boostOpenPeerInfo) { _, _ in }
        AppActions.register(.boostMakeChatAdditionControllerWithFocus) { _, _ in ViewController() }
        XCTAssertTrue(AppActions.isRegistered(.boostOpenChat))
        XCTAssertTrue(AppActions.isRegistered(.boostShareLink))
        XCTAssertTrue(AppActions.isRegistered(.boostOpenPeerInfo))
        XCTAssertTrue(AppActions.isRegistered(.boostMakeChatAdditionControllerWithFocus))
    }
}
