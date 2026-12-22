import XCTest
@testable import CurrencyFormat

final class CurrencyMinorUnitsTests: XCTestCase {
    func testStorePricesKeepTheirLastMinorUnit() {
        XCTAssertEqual(currencyMinorUnits(value: 19.99, decimalDigits: 2), 1999)
        XCTAssertEqual(currencyMinorUnits(value: 0.29, decimalDigits: 2), 29)
        XCTAssertEqual(currencyMinorUnits(value: 1.13, decimalDigits: 2), 113)
        XCTAssertEqual(currencyMinorUnits(value: 39.99, decimalDigits: 2), 3999)
    }

    func testEveryPriceUpToTenThousandRoundTrips() {
        for cents in 0 ... 1_000_000 {
            let value = NSDecimalNumber(mantissa: UInt64(cents), exponent: -2, isNegative: false).doubleValue
            XCTAssertEqual(currencyMinorUnits(value: value, decimalDigits: 2), Int64(cents))
        }
    }

    func testCurrenciesWithOtherPrecision() {
        XCTAssertEqual(currencyMinorUnits(value: 1500, decimalDigits: 0), 1500)
        XCTAssertEqual(currencyMinorUnits(value: 1.001, decimalDigits: 3), 1001)
    }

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

    func testAmountsBeyondTheIntegerRangeAreRejected() {
        XCTAssertNil(currencyMinorUnits(value: 1e19, decimalDigits: 2))
    }
}
