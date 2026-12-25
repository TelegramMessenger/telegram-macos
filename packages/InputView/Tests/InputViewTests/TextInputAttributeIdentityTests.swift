import Foundation
import XCTest
@testable import InputView
@testable import ChatInputText

final class TextInputAttributeIdentityTests: XCTestCase {
    private func runs(_ key: NSAttributedString.Key, _ first: some Hashable, _ second: some Hashable) -> Int {
        let text = NSMutableAttributedString(string: "abcdef")
        text.addAttribute(key, value: comparableValue(first), range: NSRange(location: 0, length: 3))
        text.addAttribute(key, value: comparableValue(second), range: NSRange(location: 3, length: 3))
        var count = 0
        text.enumerateAttribute(key, in: NSRange(location: 0, length: text.length)) { value, _, _ in if value != nil { count += 1 } }
        return count
    }

    func testEqualLinksAndDatesFormOneRun() {
        XCTAssertEqual(runs(TextInputAttributes.textUrl, TextInputTextUrlAttribute(url: "https://a.b"), TextInputTextUrlAttribute(url: "https://a.b")), 1)
        XCTAssertEqual(runs(TextInputAttributes.textUrl, TextInputTextUrlAttribute(url: "\u{E9}"), TextInputTextUrlAttribute(url: "e\u{301}")), 2)
        XCTAssertEqual(runs(TextInputAttributes.formattedDate, TextInputTextDateAttribute(date: 5), TextInputTextDateAttribute(date: 5)), 1)
        XCTAssertEqual(runs(TextInputAttributes.formattedDate, TextInputTextDateAttribute(date: 5), TextInputTextDateAttribute(date: 6)), 2)
    }

    func testNeighbouringQuotesAndEmojiStaySeparateUnlessTheyAreTheSameObject() {
        let quote = TextInputTextQuoteAttribute(collapsed: false), emoji = TextInputTextCustomEmojiAttribute(fileId: 1, file: nil, emoji: "🙂")
        XCTAssertEqual(runs(TextInputAttributes.quote, quote, quote), 1)
        XCTAssertEqual(runs(TextInputAttributes.quote, quote, TextInputTextQuoteAttribute(collapsed: false)), 2)
        XCTAssertEqual(runs(TextInputAttributes.customEmoji, emoji, emoji), 1)
        XCTAssertEqual(runs(TextInputAttributes.customEmoji, emoji, TextInputTextCustomEmojiAttribute(fileId: 1, file: nil, emoji: "🙂")), 2)
    }
}
