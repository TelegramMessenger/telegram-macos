import Foundation
import XCTest
@testable import WalletUI

final class WalletGiftOfferOperationTests: XCTestCase {
    func testSubmissionHoldBlocksOnlyItsAccountAndScopeUntilExpiry() throws {
        let suiteName = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        var operation = GiftOfferOperation(account: 1, scope: "gift:one", timestamp: 10, defaults: defaults)
        XCTAssertNotNil(operation)
        XCTAssertNil(GiftOfferOperation(account: 1, scope: "gift:one", timestamp: 10, defaults: defaults))
        operation?.hold(until: 20)
        operation = nil

        XCTAssertNil(GiftOfferOperation(account: 1, scope: "gift:one", timestamp: 19, defaults: defaults))
        XCTAssertNotNil(GiftOfferOperation(account: 2, scope: "gift:one", timestamp: 19, defaults: defaults))
        XCTAssertNotNil(GiftOfferOperation(account: 1, scope: "gift:two", timestamp: 19, defaults: defaults))

        let retry = try XCTUnwrap(GiftOfferOperation(account: 1, scope: "gift:one", timestamp: 20, defaults: defaults))
        retry.hold(until: 30)
        retry.finish()
        XCTAssertNotNil(GiftOfferOperation(account: 1, scope: "gift:one", timestamp: 21, defaults: defaults))
    }

    func testOfferIntentReusesItsPositiveRequestId() {
        let intent = GiftOfferIntent(account: 1, slug: UUID().uuidString, amount: 500, duration: 100)
        defer { intent.forget() }
        let requestId = intent.randomId
        XCTAssertGreaterThan(requestId, 0)
        XCTAssertEqual(intent.randomId, requestId)
    }
}
