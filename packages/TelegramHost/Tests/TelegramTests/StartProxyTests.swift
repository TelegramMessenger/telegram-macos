import SettingsRules
@testable import TelegramStart
import XCTest

final class StartProxyTests: XCTestCase {
    override func setUp() { ProxyCheckWatch.engine = nil }
    override func tearDown() { ProxyCheckWatch.engine = nil }

    func testTheStartGivesTheProxyListTheEnginesCheck() {
        XCTAssertNil(ProxyCheckWatch.engine)
        StartProxy.install()
        XCTAssertNotNil(ProxyCheckWatch.engine)
    }
}
