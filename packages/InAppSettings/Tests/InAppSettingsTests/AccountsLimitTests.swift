import InAppSettings
import XCTest

final class AccountsLimitTests: XCTestCase {
    func testOneAccountWithPremiumGivesOneMorePlace() {
        for (count, premium, room) in [(0, false, true), (2, false, true), (3, false, false), (4, false, false), (2, true, true), (3, true, true), (4, true, false)] {
            XCTAssertEqual(canAddAccount(count: count, premium: premium), room, "\(count) \(premium)")
        }
    }
}
