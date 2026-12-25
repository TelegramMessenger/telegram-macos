import LoomCore
import XCTest
@testable import StarsUI

extension CardTokenTests {
    func testCardDataNeverFollowsARedirect() {
        for provider in [PaymentProvider.stripe, .smartglocal("https://pay.test/card")] {
            (Site.moved, Site.requests, Site.reply) = (true, [], "")
            XCTAssertNotNil(record(tokenize(provider))?["error"])
            XCTAssertEqual(Site.requests.count, 1)
            XCTAssertFalse(Site.requests.contains { $0.url?.host == "elsewhere.test" })
        }
    }
}
