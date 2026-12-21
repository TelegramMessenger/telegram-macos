import XCTest
import InputDataUI
import LoomCore
import Postbox
import TelegramContext
@testable import StarsUI
final class AffiliateLoomScreensTests: XCTestCase {
    private let screenIds = [
        "affiliate.start",
        "affiliate.link",
        "affiliate.program",
        "affiliate.programs",
    ]

    override func tearDown() {
        screenIds.forEach(LoomScreenRegistry.unregister)
        super.tearDown()
    }

    func testRegisterPopulatesAffiliateScreensWithBundledDocuments() throws {
        AffiliateLoomScreens.register()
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
