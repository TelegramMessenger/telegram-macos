import XCTest
import InputDataUI
import LoomCore
@testable import SettingsUI
final class ProxyLoomScreensTests: XCTestCase {
    private let screenIds = [
        "proxy.list",
        "proxy.edit",
    ]

    override func tearDown() {
        screenIds.forEach(LoomScreenRegistry.unregister)
        super.tearDown()
    }

    func testRegisterPopulatesProxyScreensWithBundledDocuments() throws {
        ProxyLoomScreens.register()
        for id in screenIds {
            let entry = try bundledSettingsEntry(id)
            XCTAssertFalse(entry.requiresAccount, id)
        }
    }
}
