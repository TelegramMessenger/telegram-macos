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
        AppActions.unregister(.groupCallPushPeerInfo)
        AppActions.unregister(.groupCallIsExternalChatOpen)
        AppActions.unregister(.groupCallShowReactionsWindow)
        AppActions.unregister(.groupCallMessageLink)
        super.tearDown()
    }

    func testGroupCallScreenAppActionsRegisterByTypedKey() {
        XCTAssertEqual(AppAction<(LoomNavigationHost, PeerId), Void>.groupCallPushPeerInfo.name, "groupCall.pushPeerInfo")
        XCTAssertEqual(AppAction<Void, Bool>.groupCallIsExternalChatOpen.name, "groupCall.isExternalChatOpen")
        XCTAssertEqual(AppAction<(PeerId, (StickerPackItem, CGRect?) -> Void, (() -> Void)?, TelegramPresentationTheme, String, PlatformWindow?, StickerFrameSource), Void>.groupCallShowReactionsWindow.name, "groupCall.showReactionsWindow")
        XCTAssertEqual(AppAction<(String, [MessageTextEntity], Int), Any?>.groupCallMessageLink.name, "groupCall.messageLink")
        AppActions.register(.groupCallPushPeerInfo) { _, _ in }
        AppActions.register(.groupCallIsExternalChatOpen) { _, _ in false }
        AppActions.register(.groupCallShowReactionsWindow) { _, _ in }
        AppActions.register(.groupCallMessageLink) { _, _ in nil }
        XCTAssertTrue(AppActions.isRegistered(.groupCallPushPeerInfo))
        XCTAssertTrue(AppActions.isRegistered(.groupCallIsExternalChatOpen))
        XCTAssertTrue(AppActions.isRegistered(.groupCallShowReactionsWindow))
        XCTAssertTrue(AppActions.isRegistered(.groupCallMessageLink))
    }
}
