import XCTest
import Strings

final class TrimmedTests: XCTestCase {
    func testTrimmedPreservesInteriorWhitespaceAndNormalizesLineSeparators() {
        XCTAssertEqual("\u{00A0}\t👋🏽  a\u{2028}b\r\nc\u{3000}\n".trimmed, "👋🏽  a\nb\r\nc")
        XCTAssertEqual("\r\n\u{2028}\t ".trimmed, "")
        XCTAssertEqual("".trimmed, "")
    }

    func testTrimmedHandlesWhitespaceInsideGraphemeClusters() {
        XCTAssertEqual("x \u{301}".trimmed, "x")
        XCTAssertEqual("\u{0600} ".trimmed, "\u{0600}")
        XCTAssertEqual(" \u{301}x".trimmed, "\u{301}x")
    }

    func testTrimmedRemovesLongPadding() {
        let padding = String(repeating: " ", count: 2048)
        XCTAssertEqual((padding + "hello" + padding).trimmed, "hello")
    }
}
