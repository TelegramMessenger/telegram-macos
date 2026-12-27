import XCTest
@testable import Strings

final class PrettySizedTests: XCTestCase {
    func testSizesThatRoundUpToTheBaseMoveToTheNextUnit() {
        XCTAssertEqual([1_048_550, 1_048_575].map { String.prettySized(with: $0) }, ["1.0 MB", "1.0 MB"])
        XCTAssertEqual(String.prettySized(with: 1_073_741_000), "1.0 GB")
        XCTAssertEqual(String.prettySized(with: 999_960, round: true), "1.0 MB")
        XCTAssertEqual(String.prettySized(with: 1_048_575, afterDot: 2), "1.00 MB")
        XCTAssertEqual(String.prettySized(with: 1_048_575, afterDot: 0), "1 MB")
        XCTAssertEqual(String.prettySized(with: 1_048_575, removeToken: true), "1.0")
    }

    func testSizesBelowTheBaseKeepTheirUnit() {
        XCTAssertEqual(String.prettySized(with: 0), "0 B")
        XCTAssertEqual(String.prettySized(with: 1023), "1023 B")
        XCTAssertEqual(String.prettySized(with: 1024), "1 KB")
        XCTAssertEqual(String.prettySized(with: 1536), "1.5 KB")
        XCTAssertEqual(String.prettySized(with: 1_048_576), "1 MB")
        XCTAssertEqual(String.prettySized(with: 1_048_570, afterDot: 2), "1023.99 KB")
        XCTAssertEqual(String.prettySized(with: 999_000, round: true), "999 KB")
        XCTAssertEqual(String.prettySized(with: 4000, afterDot: 0, round: true), "4 KB")
        XCTAssertEqual(String.prettySized(with: Int64(2048), afterDot: 2, removeToken: true), "2.00")
        XCTAssertEqual(String.prettySized(with: 2048, forceDecimal: true), "2.0 KB")
    }

    func testTheLargestUnitDoesNotOverflow() {
        XCTAssertEqual(String.prettySized(with: 1_125_899_906_842_624), "1024 TB")
    }
}
