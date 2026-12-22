import Postbox
import TelegramCore
import XCTest
@testable import PeerInfoUI

final class AffiliateDescriptionTests: XCTestCase {
    private func program(permille: Int32) -> TelegramStarRefProgram {
        TelegramStarRefProgram(botId: PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(1)),
                               commissionPermille: permille, durationMonths: nil, endDate: nil, dailyRevenuePerUser: nil)
    }

    func testWholePercentagesDropTheTrailingZero() {
        XCTAssertTrue(affiliateDescription(program(permille: 200)).hasPrefix("20%, "))
        XCTAssertTrue(affiliateDescription(program(permille: 100)).hasPrefix("10%, "))
        XCTAssertTrue(affiliateDescription(program(permille: 1)).hasPrefix("0.1%, "))
    }

    func testFractionalPercentagesKeepTheirTenth() {
        XCTAssertTrue(affiliateDescription(program(permille: 155)).hasPrefix("15.5%, "))
        XCTAssertTrue(affiliateDescription(program(permille: 5)).hasPrefix("0.5%, "))
    }
}
