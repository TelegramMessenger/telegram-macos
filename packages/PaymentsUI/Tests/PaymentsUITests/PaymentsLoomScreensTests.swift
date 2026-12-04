import XCTest
import InputDataUI
import LoomCore
import TelegramContext
@testable import PaymentsUI

final class PaymentsLoomScreensTests: XCTestCase {
    private let screenIds = [
        "payments.card",
        "payments.selectmethod",
        "payments.shippinginfo",
        "payments.shippingmethod",
    ]

    override func tearDown() {
        screenIds.forEach(LoomScreenRegistry.unregister)
        AppActions.unregister(.paymentsFormatPhoneNumber)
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

    func testPaymentsAppActionsRegisterByTypedKey() {
        XCTAssertEqual(AppAction<String, String>.paymentsFormatPhoneNumber.name, "payments.formatPhoneNumber")
        XCTAssertFalse(AppActions.isRegistered(.paymentsFormatPhoneNumber))
        AppActions.register(.paymentsFormatPhoneNumber) { _, number in number }
        XCTAssertTrue(AppActions.isRegistered(.paymentsFormatPhoneNumber))
        AppActions.unregister(.paymentsFormatPhoneNumber)
        XCTAssertFalse(AppActions.isRegistered(.paymentsFormatPhoneNumber))
    }
}
