import PlatformServices
import XCTest
@testable import Strings

final class NumberFormattingTests: XCTestCase {
    func testPrettyNumberStopsAtTrillions() {
        let separator = SystemLanguage.formats.decimalSeparator ?? "."
        let cases: [(Int64, String)] = [
            (999, "999"), (1_000, "1K"), (1_500, "1\(separator)5K"), (1_000_000, "1M"),
            (1_000_000_000, "1B"), (1_000_000_000_000, "1T"), (999_999_999_999_999, "999\(separator)9T"),
            (1_000_000_000_000_000, "1000T"), (9_000_000_000_000_000, "9000T"),
            (999_999_999_999_999_999, "999999\(separator)9T"), (1_000_000_000_000_000_000, "1000000T"), (.max, "9223372T")
        ]
        for (value, expected) in cases { XCTAssertEqual(value.prettyNumber, expected, "\(value)") }
    }

    func testSeparatorsFollowTheSystemRegion() {
        XCTAssertEqual(Formatter.withSeparator.locale.identifier, SystemLanguage.formats.identifier)
    }

    func testRoundedFormatterTruncatesBeforeTheNextTrillion() {
        let value: Int64 = 999_999_999_999_999_999
        XCTAssertEqual(value.prettyFormatter(value, iteration: 0, rounded: true), "999999T")
    }

    func testPrettyFormatterClampsOutOfRangeIteration() {
        XCTAssertEqual(Int64(1_500).prettyFormatter(1_500, iteration: -1), "1.5K")
        XCTAssertEqual(Int64(1_000_000).prettyFormatter(1_000_000, iteration: -1), "1M")
        XCTAssertEqual(Int64(1_500).prettyFormatter(1_500, iteration: 4), "1.5T")
        XCTAssertEqual(Int64(1_000_000).prettyFormatter(1_000_000, iteration: 99), "1000T")
        XCTAssertEqual(Int64(1_000).prettyFormatter(1_000, iteration: 2), "1B")
        XCTAssertEqual(Int64(1_500).prettyFormatter(1_500, iteration: 1, rounded: true), "1M")
    }
}
