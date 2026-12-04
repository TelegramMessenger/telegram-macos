import XCTest
@testable import StarsUI

final class StarGiftActionsTests: XCTestCase {
    func testConversionExpiresExactlyAtDeadline() {
        let date: Int32 = 1_700_000_000
        let period: Int32 = 7 * 86400
        for (offset, expected) in [(Int32(0), true), (period - 1, true), (period, false), (period + 1, false)] {
            XCTAssertEqual(starGiftCanConvert(date: date, period: period, timestamp: date + offset, amount: 43, converted: false, upgraded: false, refunded: false), expected)
        }
    }

    func testConfiguredWindowAndOverflow() {
        let date: Int32 = 1_700_000_000
        XCTAssertTrue(starGiftCanConvert(date: date, period: 30 * 86400, timestamp: date + 8 * 86400, amount: 43, converted: false, upgraded: false, refunded: false))
        XCTAssertEqual(starGiftConversionDeadline(date: .max, period: .max), Int64(Int32.max) * 2)
        XCTAssertEqual(starGiftConversionDeadline(date: 100, period: -1), 100)
    }

    func testIneligibleAmountsAndFlags() {
        for amount: Int64? in [nil, -1, 0] {
            XCTAssertFalse(starGiftCanConvert(date: 1000, period: 100, timestamp: 1001, amount: amount, converted: false, upgraded: false, refunded: false))
        }
        for converted in [false, true] {
            for upgraded in [false, true] {
                for refunded in [false, true] {
                    XCTAssertEqual(starGiftCanConvert(date: 1000, period: 100, timestamp: 1001, amount: 43, converted: converted, upgraded: upgraded, refunded: refunded), !converted && !upgraded && !refunded)
                }
            }
        }
        for period: Int32 in [0, -1] {
            XCTAssertFalse(starGiftCanConvert(date: 1000, period: period, timestamp: 1001, amount: 43, converted: false, upgraded: false, refunded: false))
        }
        XCTAssertFalse(starGiftCanConvert(date: 0, period: 100, timestamp: 1, amount: 43, converted: false, upgraded: false, refunded: false))
    }
}
