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
        AppActions.unregister(.groupCallShowReactionsWindow)
        super.tearDown()
    }

    func testGroupCallScreenAppActionsRegisterByTypedKey() {
        XCTAssertEqual(AppAction<Void, Bool>.groupCallIsExternalChatOpen.name, "groupCall.isExternalChatOpen")
        XCTAssertEqual(AppAction<(PeerId, (StickerPackItem, CGRect?) -> Void, (() -> Void)?, TelegramPresentationTheme, String, PlatformWindow?, StickerFrameSource), Void>.groupCallShowReactionsWindow.name, "groupCall.showReactionsWindow")
        AppActions.register(.groupCallIsExternalChatOpen) { _, _ in false }
        AppActions.register(.groupCallShowReactionsWindow) { _, _ in }
        XCTAssertTrue(AppActions.isRegistered(.groupCallIsExternalChatOpen))
        XCTAssertTrue(AppActions.isRegistered(.groupCallShowReactionsWindow))
    }
}
