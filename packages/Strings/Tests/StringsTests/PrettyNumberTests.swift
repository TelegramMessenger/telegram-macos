import XCTest
import Strings

final class PrettyNumberTests: XCTestCase {
    private func assert(_ table: [(Int64, String)]) {
        let separator = Locale.current.decimalSeparator ?? "."
        for (value, text) in table {
            XCTAssertEqual(value.prettyNumber, text.replacingOccurrences(of: ".", with: separator), "\(value)")
        }
    }

    func testAbbreviatesWithOneTruncatedDecimal() {
        assert([
            (-5000, "-5000"), (0, "0"), (999, "999"), (1000, "1K"), (1099, "1K"), (1100, "1.1K"), (99_999, "99.9K"), (999_999, "999.9K"),
            (1_000_000, "1M"), (1_950_000, "1.9M"), (2_000_000_000, "2B"), (1_000_000_000_000, "1T"), (999_999_999_999_999, "999.9T"),
        ])
    }

    func testNumbersBeyondTheLargestUnitStayInTrillions() {
        assert([(1_000_000_000_000_000, "1000T"), (1_500_900_000_000_000, "1500.9T"), (.max, "9223372T")])
    }
}
