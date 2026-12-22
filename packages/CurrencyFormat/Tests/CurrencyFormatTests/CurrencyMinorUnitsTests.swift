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

    func testAmountsBeyondTheIntegerRangeAreRejected() {
        XCTAssertNil(currencyMinorUnits(value: 1e19, decimalDigits: 2))
    }
}
