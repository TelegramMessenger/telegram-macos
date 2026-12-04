import XCTest
import LoomCore
@testable import AffiliateUI

final class AffiliateConfirmationTests: XCTestCase {
    func testTimeoutAndClosureDismissAndIgnoreLateConfirmation() throws {
        for timeout in [false, true] {
            var updates = 0
            var replies = 0
            var confirm: (() -> Void)?
            let dismissed = expectation(description: "affiliate dialog dismissed")
            let token = LoomCallToken { _ in replies += 1 }
            let call = LoomCall(token: token, send: { _, _ in })
            Affiliate_StartLoomLibrary.confirmApply(call: call, present: { accept, cancel in
                confirm = accept
                return {
                    XCTAssertTrue(Thread.isMainThread)
                    cancel()
                    dismissed.fulfill()
                }
            }, update: { updates += 1 })

            if timeout {
                XCTAssertTrue(token.claimTimeout())
            } else {
                token.cancel()
            }
            try XCTUnwrap(confirm)()
            wait(for: [dismissed], timeout: 1)
            XCTAssertEqual(updates, 0)
            XCTAssertEqual(replies, 0)
        }
    }
}
