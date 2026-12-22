import TelegramCore
import XCTest
@testable import AIAssistantUI

final class AIAssistantForwardSendingTests: XCTestCase {
    func testForwardedFileKeepsScheduleSilenceAndPrice() {
        let price = StarsAmount(value: 5, nanos: 0)
        let chosen = AIAssistantForwardSending([
            NotificationInfoMessageAttribute(flags: [.muted]),
            OutgoingScheduleInfoMessageAttribute(scheduleTime: 100, repeatPeriod: nil),
            PaidStarsMessageAttribute(stars: price, postponeSending: false),
        ])
        XCTAssertTrue(chosen.silent)
        XCTAssertEqual(chosen.atDate, Date(timeIntervalSince1970: 100))
        XCTAssertEqual(chosen.paidStars, price)
        let plain = AIAssistantForwardSending([])
        XCTAssertFalse(plain.silent)
        XCTAssertNil(plain.atDate)
        XCTAssertNil(plain.paidStars)
    }
}
