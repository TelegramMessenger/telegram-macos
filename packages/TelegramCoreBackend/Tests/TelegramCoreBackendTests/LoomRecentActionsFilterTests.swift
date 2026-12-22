import LoomCore
import TelegramCore
import XCTest
@testable import TelegramCoreBackend

final class LoomRecentActionsFilterTests: XCTestCase {
    func testAllActionsAskForEveryEventAndCategoriesKeepTheirOwn() {
        XCTAssertEqual(RecentActionsFilter(.null).selectedFlags, .flags)
        XCTAssertEqual(RecentActionsFilter(.record(["full": .bool(true), "selectedEvents": .list([.string("newMembers")])])).selectedFlags, .flags)
        let chosen = ["newMembers", "newAdmins", "restrictions", "groupInfo"].map(Value.string)
        XCTAssertEqual(RecentActionsFilter(.record(["full": .bool(false), "selectedEvents": .list(chosen)])).selectedFlags, [.join, .invite, .unban, .ban, .unkick, .promote, .demote, .ranks, .info, .settings, .forums])
    }
}
