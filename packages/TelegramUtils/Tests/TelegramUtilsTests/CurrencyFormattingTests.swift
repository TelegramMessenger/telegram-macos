import CurrencyFormat
import TelegramCore
import TelegramUtils
import XCTest

final class CurrencyFormattingTests: XCTestCase {
    private func regional(_ text: String) -> String { text.map { $0 == "." ? walletDecimalSeparator : $0 == "," ? walletGroupingSeparator : String($0) }.joined() }

    func testPrecisionStartsAtTheDecimalPointAfterUnicodePrefixes() {
        for prefix in ["€", "🪙 ", "🇺🇸 ", "e\u{301} "] {
            XCTAssertEqual((prefix + "7.123456789").prettyCurrencyNumber, prefix + "7.1234")
            XCTAssertEqual((prefix + "7.123456789").prettyCurrencyNumberUsd, prefix + "7.12")
            XCTAssertEqual((prefix + "7.0000").prettyCurrencyNumberUsd, prefix + "7")
        }
    }

    func testSmallTonAmountKeepsItsDigits() {
        XCTAssertEqual(CurrencyAmount(amount: StarsAmount(value: 5_000_000, nanos: 0), currency: .ton).fullyFormatted, regional("0.005 TON"))
    }

    func testTruncateBeforeTrimmingFractionalZeros() {
        for (value, four, two) in [
            ("", "", ""),
            ("-1200", "-1200", "-1200"),
            ("10.", "10", "10"),
            ("0.000000001", "0", "0"),
            ("1.00019", "1.0001", "1"),
            ("-2.10999", "-2.1099", "-2.1"),
            ("1 000.01009", "1 000.01", "1 000.01"),
            ("0.99999999", "0.9999", "0.99"),
            ("0.30", "0.3", "0.3"),
            ("12.3456" + String(repeating: "9", count: 256), "12.3456", "12.34")
        ] {
            XCTAssertEqual(value.prettyCurrencyNumber, four, value)
            XCTAssertEqual(value.prettyCurrencyNumberUsd, two, value)
        }
    }
}
