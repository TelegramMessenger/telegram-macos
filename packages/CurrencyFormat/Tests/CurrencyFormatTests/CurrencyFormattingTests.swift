import PlatformServices
import XCTest
@testable import CurrencyFormat

final class CurrencyFormattingTests: XCTestCase {
    func testPaymentCurrenciesUseBotAPIPrecision() {
        let examples: [(String, Int64, String)] = [
            ("BDT", 12161, "৳ 121.61"),
            ("BND", 1316958, "$13.169,58"),
            ("LKR", 29837, "₨ 298.37"),
            ("MVR", 1541, "15.41 MVR"),
            ("MZN", 6390, "MT63.90"),
        ]
        for (code, amount, text) in examples {
            XCTAssertEqual(currencyDecimalDigits(code), 2, code)
            XCTAssertEqual(formatCurrencyAmount(amount, currency: code), text, code)
            XCTAssertEqual(fractionalToCurrencyAmount(value: Double(amount) / 100, currency: code), amount, code)
        }
    }

    func testTonAmountsFollowTheSystemRegion() {
        let decimal = SystemLanguage.formats.decimalSeparator ?? ".", grouping = SystemLanguage.formats.groupingSeparator ?? ","
        XCTAssertEqual(formatTonAmountText(1_234_500_000_000), "1\(grouping)234\(decimal)5")
        XCTAssertEqual(formatFiatValue(-0.25, currencySymbol: "$"), "$-0\(decimal)25")
        XCTAssertEqual(formatFiatValue(-0.00012, currencySymbol: "$"), "$-0\(decimal)00012")
        XCTAssertEqual(formatFiatValue(1234, currencySymbol: "$", maxDecimalPositions: 0), "$1\(grouping)234")
    }

    func testZerosAtTheEndCanBeLeftOut() {
        for (amount, code, text) in [(1200, "USD", "$12"), (1230, "USD", "$12.3"), (1234, "USD", "$12.34"), (0, "USD", "$0"), (100_500, "ZzZ", "1,005 ZzZ"), (1000, "XTR", "1,000")] as [(Int64, String, String)] {
            XCTAssertEqual(formatCurrencyAmount(amount, currency: code, trimZeros: true), text)
        }
        XCTAssertEqual(formatCurrencyAmount(1200, currency: "USD"), "$12.00")
    }

    func testUnknownCurrencyKeepsItsCode() {
        XCTAssertEqual(formatCurrencyAmount(-123456, currency: "ZzZ"), "-1,234.56 ZzZ")
        XCTAssertEqual(currencyDecimalDigits("ZzZ"), 2)
        XCTAssertEqual(fractionalToCurrencyAmount(value: 12.34, currency: "ZzZ"), 1234)
    }

    func testTonAndStarsUseTheirOwnUnits() {
        XCTAssertEqual(currencyDecimalDigits("TON"), 9)
        XCTAssertEqual(formatCurrencyAmount(1000000001, currency: "TON"), "1.000000001")
        XCTAssertEqual(fractionalToCurrencyAmount(value: 0.000000001, currency: "TON"), 1)
        XCTAssertEqual(currencyDecimalDigits("XTR"), 0)
        XCTAssertEqual(formatCurrencyAmount(-12345, currency: "XTR"), "-12,345")
        XCTAssertEqual(fractionalToCurrencyAmount(value: 15, currency: "XTR"), 15)
    }

    func testOtherCurrenciesKeepTheirFormatting() {
        XCTAssertEqual(formatCurrencyAmount(123456, currency: "usd"), "$1,234.56")
        XCTAssertEqual(formatCurrencyAmount(-123456, currency: "EUR"), "-1\u{A0}234,56 €")
        XCTAssertEqual(formatCurrencyAmount(1234, currency: "JPY"), "¥1,234")
        XCTAssertEqual(formatCurrencyAmount(1234, currency: "KWD"), "د.ك.‏ 1.234")
        XCTAssertEqual(formatCurrencyAmount(.min, currency: "JPY"), "-¥9,223,372,036,854,775,808")
    }

    func testZeroNegativeMinimumAndGroupingBoundaries() {
        XCTAssertEqual(formatCurrencyAmount(0, currency: "USD"), "$0.00")
        XCTAssertEqual(formatCurrencyAmount(0, currency: "TON"), "0.000000000")
        XCTAssertEqual(formatCurrencyAmount(0, currency: "XTR"), "0")
        XCTAssertEqual(formatCurrencyAmount(-1, currency: "USD"), "-$0.01")
        XCTAssertEqual(formatCurrencyAmount(-1, currency: "TON"), "-0.000000001")
        XCTAssertEqual(formatCurrencyAmount(999, currency: "XTR"), "999")
        XCTAssertEqual(formatCurrencyAmount(1000, currency: "XTR"), "1,000")
        XCTAssertEqual(formatCurrencyAmount(1000000, currency: "XTR"), "1,000,000")
        XCTAssertEqual(formatCurrencyAmount(123456789012, currency: "TON"), "123.456789012")
        XCTAssertEqual(formatCurrencyAmount(.min, currency: "XTR"), "-9,223,372,036,854,775,808")
        XCTAssertEqual(formatCurrencyAmount(.min, currency: "TON"), "-9,223,372,036.854775808")
        XCTAssertEqual(formatCurrencyAmount(.min, currency: "USD"), "-$92,233,720,368,547,758.08")
        XCTAssertEqual(formatCurrencyAmount(123456, currency: "CHF"), "1'234.56 CHF")
        XCTAssertEqual(formatCurrencyAmount(123456, currency: "DKK"), "1234,56 kr.")
        XCTAssertEqual(walletFormattedNumber(.min, "::"), "-9::223::372::036::854::775::808")
        XCTAssertEqual(walletFormattedNumber(.max, ""), "9223372036854775807")
    }
}
