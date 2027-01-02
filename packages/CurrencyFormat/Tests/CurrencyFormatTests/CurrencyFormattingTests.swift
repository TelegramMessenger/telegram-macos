import PlatformServices
import XCTest
@testable import CurrencyFormat

final class CurrencyFormattingTests: XCTestCase {
    func testTonAmountsFollowTheSystemRegion() {
        let decimal = SystemLanguage.formats.decimalSeparator ?? ".", grouping = SystemLanguage.formats.groupingSeparator ?? ","
        XCTAssertEqual(formatTonAmountText(1_234_500_000_000), "1\(grouping)234\(decimal)5")
        XCTAssertEqual(formatFiatValue(-0.25, currencySymbol: "$"), "$-0\(decimal)25")
        XCTAssertEqual(formatFiatValue(-0.00012, currencySymbol: "$"), "$-0\(decimal)00012")
        XCTAssertEqual(formatFiatValue(1234, currencySymbol: "$", maxDecimalPositions: 0), "$1\(grouping)234")
    }

    func testSwiftWrappersReachTheRustFormatter() {
        XCTAssertEqual(formatCurrencyAmount(123456, currency: "usd"), "$1,234.56")
        XCTAssertEqual(formatCurrencyAmount(1200, currency: "USD", trimZeros: true), "$12")
        XCTAssertEqual(fractionalToCurrencyAmount(value: 12.34, currency: "ZzZ"), 1234)
        XCTAssertEqual(walletFormattedNumber(.min, "::"), "-9::223::372::036::854::775::808")
        XCTAssertEqual(walletFormattedNumber(.max, ""), "9223372036854775807")
    }
}
