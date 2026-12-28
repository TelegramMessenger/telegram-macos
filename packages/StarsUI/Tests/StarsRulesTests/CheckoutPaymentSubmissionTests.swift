import XCTest
@testable import StarsRules

final class CheckoutPaymentSubmissionTests: XCTestCase {
    func testSecondPaymentRequiresFinishingTheFirst() {
        for finished in [false, true] {
            let submission = CheckoutPaymentSubmission()
            XCTAssertTrue(submission.begin())
            if finished { submission.finish() }
            XCTAssertEqual(submission.begin(), finished)
        }
    }
}
