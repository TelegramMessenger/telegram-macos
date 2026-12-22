import XCTest
@testable import Strings

final class NumberFormattingTests: XCTestCase {
    func testPrettyNumberStopsAtTrillionsForLargeValues() {
        XCTAssertEqual(Int64(999_999_999_999_999).prettyNumber, "999.9T")
        XCTAssertEqual(Int64(1_000_000_000_000_000).prettyNumber, "1000T")
        XCTAssertEqual(Int64(9_000_000_000_000_000).prettyNumber, "9000T")
        XCTAssertFalse(Int64.max.prettyNumber.isEmpty)
    }

    func testSmallValuesKeepExistingFormatting() {
        XCTAssertEqual(Int64(999).prettyNumber, "999")
        XCTAssertEqual(Int64(1_000).prettyNumber, "1K")
        XCTAssertEqual(Int64(1_500).prettyNumber, "1.5K")
        XCTAssertEqual(Int64(1_000_000).prettyNumber, "1M")
        XCTAssertEqual(Int64(1_000_000_000).prettyNumber, "1B")
        XCTAssertEqual(Int64(1_000_000_000_000).prettyNumber, "1T")
    }
}
