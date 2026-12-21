import XCTest
import AppAnalytics
import InputDataUI
import LoomCore
import LoomUI
import Postbox
import LoomAppKit; import Colors
import TelegramContext
@testable import StatisticsUI

final class StatisticsLoomScreensTests: XCTestCase {
    private let screenIds = ["channel.booststats", "channel.statistics", "statistics.groups", "statistics.message", "stats.sections"]

    override func tearDown() {
        screenIds.forEach(LoomScreenRegistry.unregister)
        super.tearDown()
    }

    func testRegisterPopulatesStatisticsScreensWithBundledDocuments() throws {
        StatisticsLoomScreens.register()
        for id in screenIds {
            let entry = try XCTUnwrap(LoomScreenRegistry.entry(id), id)
            XCTAssertEqual(entry.id, id)
            XCTAssertEqual(entry.access, .app)
            XCTAssertTrue(entry.requiresAccount, id)
            if id != "channel.booststats" {
                XCTAssertNotNil(entry.makeConfiguration)
            }
            guard case let .bundled(bundledId, bundle) = entry.source else {
                XCTFail("\(id) must be bundled")
                continue
            }
            XCTAssertEqual(bundledId, id)
            XCTAssertNotNil(bundle.url(forResource: id, withExtension: "loomb", subdirectory: "Loom"), id)
        }
    }

    func testStatsSectionsRequiresAccount() {
        StatisticsLoomScreens.register()
        let environment = LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) }
        XCTAssertNil(LoomScreens.controller("stats.sections", environment: environment, account: nil))
    }
}
