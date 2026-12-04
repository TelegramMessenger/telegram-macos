import AppKit
import XCTest
import InputDataUI
import LoomCore
@testable import StarsUI

final class StarsLoomScreensTests: XCTestCase {
    override class func setUp() {
        super.setUp()
        EnglishCatalog.install()
    }

    private let screenIds = [
        "stars.app_examples",
        "stars.gift_offer",
        "stars.fragment_price",
        "stars.onchain_offer",
        "stars.auction.list",
        "stars.nft_value",
    ]

    override func tearDown() {
        screenIds.forEach(LoomScreenRegistry.unregister)
        super.tearDown()
    }

    func testRegisterPopulatesStarsScreensWithBundledDocuments() throws {
        StarsLoomScreens.register()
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
