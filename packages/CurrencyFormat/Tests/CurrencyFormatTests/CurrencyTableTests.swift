import XCTest
@testable import CurrencyFormat

final class CurrencyTableTests: XCTestCase {
    private static let table = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .appendingPathComponent("../../../../Resources/data/currencies.json").standardized

    private static let paymentCurrencies: [Int: String] = [
        0: "CLP ISK JPY KRW PYG UGX VND",
        2: """
        AED AFN ALL AMD ARS AUD AZN BAM BDT BGN BND BOB BRL BYN CAD CHF CNY COP CRC CZK DKK DOP DZD EGP ETB EUR GBP GEL GHS GTQ HKD HNL HRK HUF \
        IDR ILS INR IRR JMD KES KGS KZT LBP LKR MAD MDL MMK MNT MOP MUR MVR MXN MYR MZN NGN NIO NOK NPR NZD PAB PEN PHP PKR PLN QAR RON RSD RUB \
        SAR SEK SGD SYP THB TJS TRY TTD TWD TZS UAH USD UYU UZS YER ZAR
        """,
        3: "BHD IQD JOD"
    ]

    func testEveryPaymentCurrencyUsesTheMinorUnitsOfTheBotAPI() throws {
        let entries = parseCurrencies(try Data(contentsOf: Self.table))
        for (digits, codes) in Self.paymentCurrencies {
            for code in codes.split(separator: " ").map(String.init) {
                XCTAssertEqual(entries[code]?.decimalDigits, digits, code)
                XCTAssertEqual(entries[code.lowercased()]?.decimalDigits, digits, code)
            }
        }
    }

    func testAmountsFollowTheTable() throws {
        let entries = parseCurrencies(try Data(contentsOf: Self.table))
        func text(_ amount: Int64, _ currency: String) -> String { formatCurrencyAmount(amount, currency: currency, entries: entries) }
        XCTAssertEqual(text(12_161, "BDT"), "৳ 121.61")
        XCTAssertEqual(text(1_316_958, "BND"), "$13.169,58")
        XCTAssertEqual(text(29_837, "LKR"), "₨ 298.37")
        XCTAssertEqual(text(1_541, "MVR"), "15.41 MVR")
        XCTAssertEqual(text(6_390, "MZN"), "MT63.90")
        XCTAssertEqual(text(-123_456_789, "USD"), "-$1,234,567.89")
        XCTAssertEqual(text(5, "usd"), "$0.05")
        XCTAssertEqual(text(0, "EUR"), "0,00 €")
        XCTAssertEqual(text(1_424_895, "JPY"), "¥1,424,895")
        XCTAssertEqual(text(.min, "XTR"), "-9,223,372,036,854,775,808")
    }

    func testACurrencyOutsideTheTableKeepsItsCode() {
        for table in [nil, Data("{}".utf8), Data("[]".utf8)] {
            let entries = parseCurrencies(table)
            XCTAssertEqual(formatCurrencyAmount(123_456, currency: "ves", entries: entries), "VES 1,234.56")
            XCTAssertEqual(formatCurrencyAmount(1_500_000_000, currency: "TON", entries: entries), "1.500000000")
            XCTAssertEqual(formatCurrencyAmount(2_500, currency: "XTR", entries: entries), "2,500")
        }
    }
}
