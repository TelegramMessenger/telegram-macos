import XCTest
@testable import StarsRules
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
}
