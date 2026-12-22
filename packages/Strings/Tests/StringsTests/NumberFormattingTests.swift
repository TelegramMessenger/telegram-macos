import XCTest
@testable import Strings

final class NumberFormattingTests: XCTestCase {
    func testPrettyNumberStopsAtTrillions() {
        let separator = Locale.current.decimalSeparator ?? "."
        let cases: [(Int64, String)] = [
            (999, "999"), (1_000, "1K"), (1_500, "1\(separator)5K"), (1_000_000, "1M"),
            (1_000_000_000, "1B"), (1_000_000_000_000, "1T"), (999_999_999_999_999, "999\(separator)9T"),
            (1_000_000_000_000_000, "1000T"), (9_000_000_000_000_000, "9000T"),
            (999_999_999_999_999_999, "999999\(separator)9T"), (1_000_000_000_000_000_000, "1000000T"), (.max, "9223372T")
        ]
        for (value, expected) in cases { XCTAssertEqual(value.prettyNumber, expected, "\(value)") }
    }

    func testRoundedFormatterTruncatesBeforeTheNextTrillion() {
        let value: Int64 = 999_999_999_999_999_999
        XCTAssertEqual(value.prettyFormatter(value, iteration: 0, rounded: true), "999999T")
    }
}
