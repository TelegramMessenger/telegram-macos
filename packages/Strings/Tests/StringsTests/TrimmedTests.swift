import Strings
import XCTest

final class TrimmedTests: XCTestCase {
    func testSpacesGoFromBothEndsOnly() {
        for (text, expected) in [("", ""), (" \t\r\n\u{2028}\u{3000}", ""), ("\u{a0}a  b\u{2028}c\r\nd\u{200b}\n", "a  b\nc\r\nd"), ("👋🏽", "👋🏽")] {
            XCTAssertEqual(Array(text.trimmed.unicodeScalars), Array(expected.unicodeScalars), text.debugDescription)
        }
    }

    func testASpaceWithACombiningMarkEndsTheText() {
        for (text, expected) in [("a \u{301}", "a"), (" \u{301}a", "\u{301}a"), ("a \u{301} \u{301}\n", "a"), ("\u{600} ", "\u{600}")] {
            XCTAssertEqual(Array(text.trimmed.unicodeScalars), Array(expected.unicodeScalars), text.debugDescription)
        }
    }

    func testLongPaddingIsRemoved() {
        let padding = String(repeating: " ", count: 32_000)
        XCTAssertEqual((padding + "hello" + padding).trimmed, "hello")
    }
}
