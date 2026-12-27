import XCTest
@testable import StarsRules

final class StarPurchaseSessionTests: XCTestCase {
    func testDismissWhilePayingDetachesAndKeepsTheResult() throws {
        let session = StarPurchaseSession()
        let attempt = try XCTUnwrap(session.begin())
        XCTAssertTrue(session.markPaying(attempt))
        XCTAssertEqual(session.close(), .detached)
        XCTAssertFalse(session.isOpen)
        XCTAssertTrue(session.finish(attempt, paid: true))
    }

    func testDetachedPaymentFailureIsStillReported() throws {
        let session = StarPurchaseSession()
        let attempt = try XCTUnwrap(session.begin())
        session.markPaying(attempt)
        XCTAssertEqual(session.close(), .detached)
        XCTAssertTrue(session.finish(attempt))
        XCTAssertFalse(session.finish(attempt))
    }

    func testDismissDuringTopUpCancels() throws {
        let session = StarPurchaseSession()
        let attempt = try XCTUnwrap(session.begin())
        XCTAssertEqual(session.close(), .cancelled)
        XCTAssertFalse(session.finish(attempt))
    }

    func testDismissWhenIdleCancels() {
        XCTAssertEqual(StarPurchaseSession().close(), .cancelled)
    }

    func testSecondDismissIsIgnored() throws {
        let session = StarPurchaseSession()
        let attempt = try XCTUnwrap(session.begin())
        session.markPaying(attempt)
        XCTAssertEqual(session.close(), .detached)
        XCTAssertEqual(session.close(), .alreadyClosed)
        XCTAssertTrue(session.finish(attempt, paid: true))
    }

    func testNoNewAttemptAfterDismiss() throws {
        let session = StarPurchaseSession()
        let attempt = try XCTUnwrap(session.begin())
        session.markPaying(attempt)
        _ = session.close()
        XCTAssertNil(session.begin())
        XCTAssertFalse(session.isCurrent(attempt))
        XCTAssertFalse(session.markPaying(attempt))
    }

    func testPaidPurchaseClosesTheSession() throws {
        let session = StarPurchaseSession()
        let attempt = try XCTUnwrap(session.begin())
        session.markPaying(attempt)
        XCTAssertTrue(session.finish(attempt, paid: true))
        XCTAssertEqual(session.close(), .alreadyClosed)
    }
}
