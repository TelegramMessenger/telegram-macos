import XCTest
@testable import WebAppUI

final class BrowserAttachMenuTests: XCTestCase {
    func testTheItemFollowsWhatTelegramAccepted() {
        var menu = BrowserAttachMenu()
        XCTAssertFalse(menu.item != "none" || menu.start(install: true) || menu.start(install: false))
        menu.isInstalled = true
        for (install, accepted, item) in [(false, false, "remove"), (false, true, "install"), (true, false, "install"), (true, true, "remove")] {
            XCTAssertFalse(menu.start(install: !install))
            XCTAssertTrue(menu.start(install: install))
            XCTAssertFalse(menu.item != "none" || menu.start(install: install))
            menu.finish(install: install, accepted: accepted)
            XCTAssertEqual(menu.item, item)
        }
    }
}
