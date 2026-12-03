import XCTest
import InputDataUI
import LoomCore
@testable import WebAppUI

final class WebAppLoomScreensTests: XCTestCase {
    private let screenIds = [
        "webapp.transferdata",
        "webapp.popup",
        "webapp.emojistatus_permission",
    ]

    override func tearDown() {
        screenIds.forEach(LoomScreenRegistry.unregister)
        super.tearDown()
    }

    func testRegisterPopulatesWebAppScreensWithBundledDocuments() throws {
        WebAppLoomScreens.register()
        for id in screenIds {
            let entry = try XCTUnwrap(LoomScreenRegistry.entry(id), id)
            XCTAssertEqual(entry.id, id)
            XCTAssertEqual(entry.access, .app)
            guard case let .bundled(bundledId, bundle) = entry.source else {
                XCTFail("\(id) must be bundled")
                continue
            }
            XCTAssertEqual(bundledId, id)
            XCTAssertNotNil(bundle.url(forResource: id, withExtension: "loomb", subdirectory: "Loom"), id)
        }
    }
}
