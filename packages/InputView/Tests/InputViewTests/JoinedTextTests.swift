import Foundation
import XCTest
@testable import InputView

final class JoinedTextTests: XCTestCase {
    func testCopiedTextIsTrimmedNextToAJoinedCharacter() {
        for (text, copy) in [("a\u{fffc}\u{fe0f}b", "a\n\u{fe0f}b"), ("a\u{fffc}\u{200d}b", "a\n\u{200d}b"), (" \u{301}a", "\u{301}a"), ("\r\na\r\n", "a")] {
            XCTAssertTrue(ChatTextCopy.trimmed(text).utf16.elementsEqual(copy.utf16), "\(Array(text.utf16))")
        }
    }

    func testAnExpandedTokenLeavesTheAccentBehindIt() throws {
        let tokens = try InputTextTokens(pattern: NSRegularExpression(pattern: "<token>"), title: { _ in "Token" }, accessibilityLabel: { _ in nil }, expanded: { _ in "hello" })
        let text = NSMutableAttributedString(string: "a<token>\u{301}z")
        text.addAttribute(TextInputAttributes.bold, value: true as NSNumber, range: NSRange(location: 1, length: 7))
        let expanded = tokens.expandedText(text)
        XCTAssertTrue(expanded.string.utf16.elementsEqual("ahello\u{301}z".utf16))
        XCTAssertEqual(expanded.length, 8)
        XCTAssertEqual(chatTextAttributes(from: expanded), [.bold(1 ..< 6)])
    }
}
