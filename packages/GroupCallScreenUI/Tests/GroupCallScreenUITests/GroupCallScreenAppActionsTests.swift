import XCTest
import ChatModeTypes
import EntertainmentUI
import Postbox
import TGUIKit
import TelegramContext
import TelegramCore
import TelegramCallsCore
import TelegramMediaUtils
import TelegramTheme
import TelegramUtils
@testable import GroupCallScreenUI

final class GroupCallScreenAppActionsTests: XCTestCase {
    override func tearDown() {
        AppActions.unregister(.groupCallPushPeerInfo)
        AppActions.unregister(.groupCallIsExternalChatOpen)
        AppActions.unregister(.groupCallShowReactionsWindow)
        AppActions.unregister(.groupCallMakeReactionsListView)
        AppActions.unregister(.groupCallFormatMessageText)
        AppActions.unregister(.groupCallCachedGroupCallContexts)
        super.tearDown()
    }

    func testGroupCallScreenAppActionsRegisterByTypedKey() {
        XCTAssertEqual(AppAction<(NavigationViewController, PeerId), Void>.groupCallPushPeerInfo.name, "groupCall.pushPeerInfo")
        XCTAssertEqual(AppAction<Void, Bool>.groupCallIsExternalChatOpen.name, "groupCall.isExternalChatOpen")
        XCTAssertEqual(AppAction<(PeerId, (StickerPackItem, NSRect?) -> Void, (() -> Void)?, TelegramPresentationTheme, String, Window?, NSView & StickerFramesCollector), Void>.groupCallShowReactionsWindow.name, "groupCall.showReactionsWindow")
        XCTAssertEqual(AppAction<(NSRect, [ContextReaction], (MessageReaction.Reaction, Bool, NSRect?) -> Void, ((NSView & StickerFramesCollector) -> Void)?, TelegramPresentationTheme, Window?), NSView>.groupCallMakeReactionsListView.name, "groupCall.makeReactionsListView")
        XCTAssertEqual(AppAction<(String, [MessageTextEntity]), NSAttributedString>.groupCallFormatMessageText.name, "groupCall.formatMessageText")
        XCTAssertEqual(AppAction<Void, AccountGroupCallContextCacheImpl>.groupCallCachedGroupCallContexts.name, "groupCall.cachedGroupCallContexts")
        AppActions.register(.groupCallPushPeerInfo) { _, _ in }
        AppActions.register(.groupCallIsExternalChatOpen) { _, _ in false }
        AppActions.register(.groupCallShowReactionsWindow) { _, _ in }
        AppActions.register(.groupCallMakeReactionsListView) { _, _ in NSView() }
        AppActions.register(.groupCallFormatMessageText) { _, _ in NSAttributedString() }
        XCTAssertTrue(AppActions.isRegistered(.groupCallPushPeerInfo))
        XCTAssertTrue(AppActions.isRegistered(.groupCallIsExternalChatOpen))
        XCTAssertTrue(AppActions.isRegistered(.groupCallShowReactionsWindow))
        XCTAssertTrue(AppActions.isRegistered(.groupCallMakeReactionsListView))
        XCTAssertTrue(AppActions.isRegistered(.groupCallFormatMessageText))
    }
}
