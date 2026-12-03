import XCTest
@testable import StarsUI

final class StarPurchaseSessionTests: XCTestCase {
    override class func setUp() {
        super.setUp()
        EnglishCatalog.install()
    }

    func testDismissWhilePayingDetachesAndKeepsTheResult() {
        let session = StarPurchaseSession()
        guard let attempt = session.begin() else {
            return XCTFail()
        }
        XCTAssertTrue(session.markPaying(attempt))
        XCTAssertEqual(session.close(), .detached)
        XCTAssertFalse(session.isOpen)
        XCTAssertTrue(session.finish(attempt, paid: true))
    }

    func testDetachedPaymentFailureIsStillReported() {
        let session = StarPurchaseSession()
        guard let attempt = session.begin() else {
            return XCTFail()
        }
        session.markPaying(attempt)
        XCTAssertEqual(session.close(), .detached)
        XCTAssertTrue(session.finish(attempt))
        XCTAssertFalse(session.finish(attempt))
    }

    func testDismissDuringTopUpCancels() {
        let session = StarPurchaseSession()
        guard let attempt = session.begin() else {
            return XCTFail()
        }
        XCTAssertEqual(session.close(), .cancelled)
        XCTAssertFalse(session.finish(attempt))
    }

    func testDismissWhenIdleCancels() {
        XCTAssertEqual(StarPurchaseSession().close(), .cancelled)
    }

    func testSecondDismissIsIgnored() {
        let session = StarPurchaseSession()
        guard let attempt = session.begin() else {
            return XCTFail()
        }
        session.markPaying(attempt)
        XCTAssertEqual(session.close(), .detached)
        XCTAssertEqual(session.close(), .alreadyClosed)
        XCTAssertTrue(session.finish(attempt, paid: true))
    }

    func testNoNewAttemptAfterDismiss() {
        let session = StarPurchaseSession()
        guard let attempt = session.begin() else {
            return XCTFail()
        }
        session.markPaying(attempt)
        _ = session.close()
        XCTAssertNil(session.begin())
        XCTAssertFalse(session.isCurrent(attempt))
        XCTAssertFalse(session.markPaying(attempt))
    }

    func testPaidPurchaseClosesTheSession() {
        let session = StarPurchaseSession()
        guard let attempt = session.begin() else {
            return XCTFail()
        }
        session.markPaying(attempt)
        XCTAssertTrue(session.finish(attempt, paid: true))
        XCTAssertEqual(session.close(), .alreadyClosed)
    }
}
