import XCTest
@testable import StarsRules

final class StarPurchaseSessionTests: XCTestCase {
    func testDismissWhilePayingKeepsExactlyOneResult() throws {
        for (paid, dismissAgain) in [(true, false), (false, false), (true, true)] {
            let session = StarPurchaseSession()
            let attempt = try XCTUnwrap(session.begin())
            XCTAssertTrue(session.markPaying(attempt))
            XCTAssertEqual(session.close(), .detached)
            XCTAssertFalse(session.isOpen)
            if dismissAgain { XCTAssertEqual(session.close(), .alreadyClosed) }
            XCTAssertTrue(paid ? session.finish(attempt, paid: true) : session.finish(attempt))
            XCTAssertFalse(session.finish(attempt))
        }
    }

    func testDismissPreventsNewAttemptsAndCancelsOnlyTopUp() throws {
        for paying in [false, true] {
            let session = StarPurchaseSession()
            let attempt = try XCTUnwrap(session.begin())
            if paying { XCTAssertTrue(session.markPaying(attempt)) }
            XCTAssertEqual(session.close(), paying ? .detached : .cancelled)
            if !paying { XCTAssertFalse(session.finish(attempt)) }
            XCTAssertNil(session.begin())
            XCTAssertFalse(session.isCurrent(attempt))
            XCTAssertFalse(session.markPaying(attempt))
        }
    }

    func testClosingAnIdleOrPaidSession() throws {
        XCTAssertEqual(StarPurchaseSession().close(), .cancelled)
        let session = StarPurchaseSession()
        let attempt = try XCTUnwrap(session.begin())
        XCTAssertTrue(session.markPaying(attempt))
        XCTAssertTrue(session.finish(attempt, paid: true))
        XCTAssertEqual(session.close(), .alreadyClosed)
    }
}
