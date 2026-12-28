import XCTest
import Postbox
import PlatformServices; import LoomUI; import Colors
import TelegramContext
import TelegramCore
import TelegramCallsCore
import LottiePlayer
import TelegramTheme
import TelegramUtils
@testable import GroupCallScreenUI

final class GroupCallScreenAppActionsTests: XCTestCase {
    override func tearDown() {
        AppActions.unregister(.groupCallIsExternalChatOpen)
        super.tearDown()
    }

    #if !canImport(AppKit)
    func testGroupCallPinFollowsTheWindowStackingRequest() throws {
        let window = makeGroupWindow(isStream: false)
        try XCTUnwrap(window as? LoomPresentedWindow).staysOnTop = true
        XCTAssertTrue(window.isPinned)
    }
    #endif

    func testGroupCallScreenAppActionsRegisterByTypedKey() {
        XCTAssertEqual(AppAction<Void, Bool>.groupCallIsExternalChatOpen.name, "groupCall.isExternalChatOpen")
        AppActions.register(.groupCallIsExternalChatOpen) { _, _ in false }
        XCTAssertTrue(AppActions.isRegistered(.groupCallIsExternalChatOpen))
    }
}
