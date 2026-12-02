import XCTest
import AppAnalytics
import Postbox
import TelegramContext
@testable import GroupsInCommonUI

final class GroupsInCommonAppActionsTests: XCTestCase {
    override func tearDown() {
        AppActions.unregister(.groupsInCommonOpenChat)
        super.tearDown()
    }

    func testGroupsInCommonAppActionsRegisterByTypedKey() {
        XCTAssertEqual(AppAction<(PeerId, AnalyticsContext), Void>.groupsInCommonOpenChat.name, "groupsInCommon.openChat")
        XCTAssertFalse(AppActions.isRegistered(.groupsInCommonOpenChat))
        AppActions.register(.groupsInCommonOpenChat) { _, _ in }
        XCTAssertTrue(AppActions.isRegistered(.groupsInCommonOpenChat))
        AppActions.unregister(.groupsInCommonOpenChat)
        XCTAssertFalse(AppActions.isRegistered(.groupsInCommonOpenChat))
    }
}
