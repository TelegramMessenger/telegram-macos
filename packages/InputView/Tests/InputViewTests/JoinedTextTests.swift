import Foundation
import LoomCore
import LoomUI
import TelegramCore
import XCTest
@testable import ChatInputText

final class JoinedTextTests: XCTestCase {
    func testCopiedTextIsTrimmedNextToAJoinedCharacter() {
        for (text, copy) in [("a\u{fffc}\u{fe0f}b", "a\n\u{fe0f}b"), ("a\u{fffc}\u{200d}b", "a\n\u{200d}b"), (" \u{301}a", "\u{301}a"), ("\r\na\r\n", "a")] {
            XCTAssertTrue(ChatTextCopy.trimmed(text).utf16.elementsEqual(copy.utf16), "\(Array(text.utf16))")
        }
    }

    func testCopiedQuotesKeepTheirPlacesAndCodeLosesTheQuote() {
        let text = NSMutableAttributedString(string: "one two code"), colors = LoomQuoteColors(main: .black)
        text.addAttribute(TextInputAttributes.quote, value: TextViewBlockQuoteData(id: 1, colors: colors, collapsable: true), range: NSRange(location: 0, length: 3))
        text.addAttribute(TextInputAttributes.quote, value: TextViewBlockQuoteData(id: 2, colors: colors), range: NSRange(location: 4, length: 3))
        text.addAttribute(TextInputAttributes.quote, value: TextViewBlockQuoteData(id: 3, colors: colors, isCode: true), range: NSRange(location: 8, length: 4))
        XCTAssertEqual(chatTextAttributes(from: chatTextInputCopyText(text)), [.quote(0 ..< 3, true), .quote(4 ..< 7, false)])
    }

    func testAKeptQuoteStaysOneQuote() {
        let quote: [ChatTextInputAttribute] = [.quote(0 ..< 4, true)], live = chatInputStateText("abcd", attributes: quote), joined = NSMutableAttributedString(attributedString: live)
        joined.append(chatInputStateText("abcd", attributes: quote, reusing: live))
        XCTAssertEqual(chatTextAttributes(from: joined), [.quote(0 ..< 8, true)])
        joined.append(chatInputStateText("abcd", attributes: quote))
        XCTAssertEqual(chatTextAttributes(from: joined), [.quote(0 ..< 8, true), .quote(8 ..< 12, true)])
    }

    func testACodeBlockMayStartWithAnEmoji() {
        for (text, code) in [("```🚀 deploy```", "🚀 deploy"), ("```\n🚀 deploy\n```", "🚀 deploy"), ("```🚀```", "🚀")] {
            let block = ChatTextInputState(inputText: text, selectionRange: 0 ..< 0, attributes: []).subInputState(from: NSRange(location: 0, length: text.utf16.count))
            XCTAssertEqual(block.inputText, code)
            XCTAssertEqual(block.messageTextEntities([]), [MessageTextEntity(range: 0 ..< code.utf16.count, type: .Pre(language: ""))])
        }
    }
}
