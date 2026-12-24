import Foundation
import FoundationUtils
import XCTest

final class SpokenLabelTests: XCTestCase {
    func testArrowsAtTheEndAreNotSpoken() {
        for (text, spoken) in [
            ("Settings ›", "Settings"), ("Settings>", "Settings"), ("Settings →", "Settings"), ("Settings ❯ ", "Settings"), ("Settings > › \n → ❯\n", "Settings"), ("Settings\n>", "Settings"),
            ("Settings\u{2028}\u{3000}\u{A0}\u{2009}>", "Settings"), ("a\r\n>", "a"), ("🤡>", "🤡"), ("e\u{301} ›", "e\u{301}"), ("a\u{200B}>", "a\u{200B}"), ("a\0 >", "a\0"),
        ] {
            assertSpoken(text, spoken)
        }
    }

    func testOtherTextStaysTheSame() {
        for text in ["", "a", "a > b", "> a", "a »", "a ›.", "a >\u{301}", "a >\u{FE0F}", "a  \n  b", "\0", "a\0", "\u{301}"] {
            assertSpoken(text, text)
            assertSpoken(" \t\r\n\u{85}\u{A0}\u{2029}" + text + "\u{3000}\u{2028}\n ", text)
        }
        assertSpoken(" \n\u{2003}", "")
    }

    func testAnArrowAloneIsSpoken() {
        for (text, spoken) in [(">", ">"), (" › ", "›"), (">>", ">"), ("→ > ❯", "→"), ("❯\n\n>", "❯")] {
            assertSpoken(text, spoken)
        }
    }

    func testAZeroWidthSpaceIsTrimmedOnlyWhereFoundationTrimsIt() {
        let isTrimmed = CharacterSet.whitespacesAndNewlines.contains("\u{200B}")
        assertSpoken("\u{200B}>", isTrimmed ? ">" : "\u{200B}")
        assertSpoken("a\u{200B}", isTrimmed ? "a" : "a\u{200B}")
    }

    func testALongRunOfSpacesTakesNoMoreWork() {
        let text = "a" + String(repeating: " ", count: 60_000) + "b"
        let start = Date()
        assertSpoken(text, text)
        assertSpoken(text + " ›", text)
        XCTAssertLessThan(Date().timeIntervalSince(start), 10)
    }

    private func assertSpoken(_ text: String, _ expected: String, line: UInt = #line) {
        XCTAssertEqual(Array(String.spokenLabel(text).unicodeScalars), Array(expected.unicodeScalars), line: line)
    }
}
