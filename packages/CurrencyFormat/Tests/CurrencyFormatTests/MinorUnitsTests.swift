import XCTest
@testable import CurrencyFormat

final class MinorUnitsTests: XCTestCase {
    func testStorePricesKeepTheirLastCent() {
        for (price, cents) in [(0.29, 29), (1.13, 113), (4.99, 499), (16.99, 1699), (19.99, 1999), (69.99, 6999), (79.99, 7999)] as [(Double, Int64)] {
            XCTAssertEqual(minorUnits(of: price, decimalDigits: 2), cents, "\(price)")
        }
    }

    func testEveryPriceUpToAHundredRoundTrips() {
        for (digits, factor) in [(0, 1), (1, 10), (2, 100), (3, 1_000)] as [(Int, Int64)] {
            for amount in 0 ... 100 * factor {
                XCTAssertEqual(minorUnits(of: NSDecimalNumber(mantissa: UInt64(amount), exponent: Int16(-digits), isNegative: false).doubleValue, decimalDigits: digits), amount)
            }
        }
    }

    func testValuesOutsideInt64HaveNoAmount() {
        for value in [Double.nan, .infinity, -.infinity, 1e17, 9_223_372_036_854_775_807] {
            XCTAssertNil(minorUnits(of: value, decimalDigits: 2), "\(value)")
        }
        XCTAssertNil(minorUnits(of: 9_223_372_036_854_775_808, decimalDigits: 0))
    }
}
