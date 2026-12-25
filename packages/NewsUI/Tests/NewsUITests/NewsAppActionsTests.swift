import Foundation
import InputDataUI
import LoomUI
import XCTest
import Postbox
import TelegramContext
import TelegramCore
@testable import NewsUI

final class NewsAppActionsTests: XCTestCase {
    func testNewsSettingsRoutesKeepTheirAccountRequirements() {
        let routes = ["": true, ".hidden": true, ".language": true, ".interests": false, ".folders": false]
        for (suffix, needsAccount) in routes {
            let id = "news.settings" + suffix
            XCTAssertEqual(LoomScreenRegistry.entry(id)?.header.requiresAccount, needsAccount)
        }
    }

    override func tearDown() {
        AppActions.unregister(.newsNavigationGuard)
        AppActions.unregister(.newsMakePostContent)
        AppActions.unregister(.newsOpenComments)
        super.tearDown()
    }

    func testNewsAppActionsRegisterByTypedKey() {
        XCTAssertEqual(AppAction<Void, (() -> Bool)?>.newsNavigationGuard.name, "news.navigationGuard")
        XCTAssertEqual(AppAction<(Message, CGFloat, CGFloat, (MessageId, EngineFeedAction) -> Void, (PeerId, MessageId?) -> Void), NewsNativePostContent?>.newsMakePostContent.name, "news.makePostContent")
        XCTAssertEqual(AppAction<MessageId, Void>.newsOpenComments.name, "news.openComments")
        AppActions.register(.newsNavigationGuard) { _, _ in nil }
        AppActions.register(.newsMakePostContent) { _, _ in nil }
        XCTAssertTrue(AppActions.isRegistered(.newsNavigationGuard))
        XCTAssertTrue(AppActions.isRegistered(.newsMakePostContent))
    }
}
