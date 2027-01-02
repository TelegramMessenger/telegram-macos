import XCTest
@testable import CurrencyFormat

final class CurrencyMinorUnitsTests: XCTestCase {
    func testConversionChecksTheRoundedResultAtBothIntegerLimits() {
        let upper = Double(Int64.max)
        let lower = Double(Int64.min)
        XCTAssertEqual(currencyMinorUnits(value: upper.nextDown, decimalDigits: 0), Int64(upper.nextDown))
        XCTAssertEqual(currencyMinorUnits(value: lower, decimalDigits: 0), .min)
        for value in [upper, lower.nextDown, .infinity, -.infinity, .nan] {
            XCTAssertNil(currencyMinorUnits(value: value, decimalDigits: 0))
        }
        XCTAssertNil(currencyMinorUnits(value: upper / 100, decimalDigits: 2))
        XCTAssertNil(currencyMinorUnits(value: -1e19, decimalDigits: 2))
        XCTAssertEqual(currencyMinorUnits(value: -1.125, decimalDigits: 2), -113)
    }
}
