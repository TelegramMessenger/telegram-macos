import XCTest
@testable import PaymentsUI

final class CheckoutPaymentSubmissionTests: XCTestCase {
    func testSecondPayWhileAPaymentIsInFlightIsRefused() {
        let submission = CheckoutPaymentSubmission()
        XCTAssertTrue(submission.begin())
        XCTAssertFalse(submission.begin())
    }

    func testPayIsAllowedAgainAfterTheResultArrives() {
        let submission = CheckoutPaymentSubmission()
        XCTAssertTrue(submission.begin())
        submission.finish()
        XCTAssertTrue(submission.begin())
    }

    func testClosingWhileAPaymentIsInFlightDoesNotReportCancelled() {
        let submission = CheckoutPaymentSubmission()
        XCTAssertTrue(submission.begin())
        XCTAssertNil(submission.close())
        submission.finish()
        XCTAssertNil(submission.close())
        XCTAssertFalse(submission.begin())
    }

    func testClosingWithNoPaymentInFlightReportsCancelled() {
        let submission = CheckoutPaymentSubmission()
        XCTAssertEqual(submission.close(), .cancelled)
        XCTAssertNil(submission.close())
        XCTAssertFalse(submission.begin())
    }
}
