import XCTest
import InputDataUI
import LoomCore
@testable import StarsUI
final class PaymentsLoomScreensTests: XCTestCase {
    private let screenIds = [
        "payments.checkout", "payments.card",
        "payments.selectmethod",
        "payments.shippinginfo",
        "payments.shippingmethod",
    ]

    override func tearDown() {
        screenIds.forEach(LoomScreenRegistry.unregister)
        super.tearDown()
    }

    func testRegisterPopulatesPaymentsScreensWithBundledDocuments() throws {
        PaymentsLoomScreens.register()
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
