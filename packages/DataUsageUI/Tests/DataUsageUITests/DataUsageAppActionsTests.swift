import XCTest
import InputDataUI
import TelegramContext
import TelegramCore
@testable import DataUsageUI

final class DataUsageAppActionsTests: XCTestCase {
    func testDataUsageScreensAndAppActionsRegister() {
        XCTAssertNotNil(LoomScreenRegistry.entry("storage.usage"))
        let action = AppAction<EnginePeer.Id?, Void>.dataUsageClearWidgetStorage
        XCTAssertEqual(action.name, "dataUsage.clearWidgetStorage")
        AppActions.register(action) { _, _ in }
        defer { AppActions.unregister(action) }
        XCTAssertTrue(AppActions.isRegistered(action))
    }
}
