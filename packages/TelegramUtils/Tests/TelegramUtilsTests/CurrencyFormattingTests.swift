import TelegramUtils
import XCTest

final class CurrencyFormattingTests: XCTestCase {
    func testPrecisionStartsAtTheDecimalPointAfterUnicodePrefixes() {
        for prefix in ["€", "🪙 ", "🇺🇸 ", "e\u{301} "] {
            XCTAssertEqual((prefix + "7.123456789").prettyCurrencyNumber, prefix + "7.1234")
            XCTAssertEqual((prefix + "7.123456789").prettyCurrencyNumberUsd, prefix + "7.12")
            XCTAssertEqual((prefix + "7.0000").prettyCurrencyNumberUsd, prefix + "7")
        }
    }

    func testSuggestedPostTonShareAcceptsThousandsOfTon() {
        for (nanotons, shown) in [
            (Int64(1_500_000_000), "1.27"),
            (999_000_000_000, "849.15"),
            (1_000_000_000_000, "850"),
            (10_000_000_000_000, "8500")
        ] {
            XCTAssertEqual(suggestedPostTonShare(nanotons, share: 0.85), shown)
        }
    }

    func testSuggestedPostTonShareIsNotACentShortFromFloatingPointError() {
        for (nanotons, shown) in [
            (Int64(9_000_000_000), "7.65"),
            (13_000_000_000, "11.05"),
            (3_400_000_000, "2.89"),
            (1_000_000_000, "0.85"),
            (10_000, "0"),
        ] {
            XCTAssertEqual(suggestedPostTonShare(nanotons, share: 0.85), shown, "\(nanotons)")
        }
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
