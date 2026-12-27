import XCTest
import InputDataUI
import Postbox
import TelegramContext
@testable import DataUsageUI

final class DataUsageAppActionsTests: XCTestCase {
    func testDataUsageScreensAndAppActionsRegister() {
        XCTAssertNotNil(LoomScreenRegistry.entry("storage.usage"))
        let action = AppAction<PeerId?, Void>.dataUsageClearWidgetStorage
        XCTAssertEqual(action.name, "dataUsage.clearWidgetStorage")
        AppActions.register(action) { _, _ in }
        defer { AppActions.unregister(action) }
        XCTAssertTrue(AppActions.isRegistered(action))
    }
}
