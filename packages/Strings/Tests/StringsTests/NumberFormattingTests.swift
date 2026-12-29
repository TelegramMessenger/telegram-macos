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

    func testGroupedIntegerBoundaries() {
        let formatter = Formatter.separating(in: Locale(identifier: "en_US"))
        let cases: [(Int, String)] = [(-5_000, "-5,000"), (0, "0"), (999, "999"), (1_000, "1,000"), (12_045, "12,045"), (100_000, "100,000"), (1_000_007, "1,000,007"), (.max, "9,223,372,036,854,775,807")]
        for (value, expected) in cases { XCTAssertEqual(formatter.string(for: value), expected) }
    }

    func testSeparatorsFollowTheSystemRegion() {
        defer { SystemLanguage.refresh() }
        for region in ["en-US", "de-CH", "de-DE"] {
            SystemLanguage.refresh(SystemLanguage(preferred: ["en-US"], formats: region))
            XCTAssertEqual(Formatter.withSeparator.locale.identifier, SystemLanguage.formats.identifier)
            XCTAssertEqual(12_045.formattedWithSeparator, Formatter.separating(in: SystemLanguage.formats).string(for: 12_045))
        }
        for (region, grouped) in [("en-US", "12,045"), ("de-DE", "12.045")] {
            XCTAssertEqual(Formatter.separating(in: Locale(identifier: region)).string(for: 12_045), grouped)
        }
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

    func testDigitsAreGroupedAsTheLanguageWritesThem() {
        let cases = [
            ("en_IN", "999", "12,345", "1,23,456", "-12,34,56,789"),
            ("hi_IN", "999", "12,345", "1,23,456", "-12,34,56,789"),
            ("en_US", "999", "12,345", "123,456", "-123,456,789"),
            ("de_DE", "999", "12.345", "123.456", "-123.456.789"),
            ("es_ES", "999", "12.345", "123.456", "-123.456.789"),
        ]
        for (language, hundreds, thousands, lakh, crores) in cases {
            let formatter = Formatter.separating(in: Locale(identifier: language))
            XCTAssertEqual([999, 12_345, 123_456, -123_456_789].map { formatter.string(for: $0) }, [hundreds, thousands, lakh, crores], language)
        }
        XCTAssertEqual(Formatter.separating(in: Locale(identifier: "es_ES")).string(for: 1_234), "1234")
        XCTAssertEqual(Formatter.separating(in: Locale(identifier: "en_IN")).string(for: 1_234_567.25), "12,34,567.25")
    }
}
