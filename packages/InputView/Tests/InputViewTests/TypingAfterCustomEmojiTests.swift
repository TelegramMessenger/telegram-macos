import Colors
import Foundation
import PlatformServices
import XCTest
@testable import InputView
@testable import ChatInputText

final class TypingAfterCustomEmojiTests: XCTestCase {
    private let none = NSRange(location: NSNotFound, length: 0)
    private var window: AnyObject?

    private func editor(_ text: String, _ attribute: ChatTextInputAttribute, caret: Int) -> PlatformTextEditor {
        prepareEditors()
        let input = ChatInputTextView(frame: CGRect(x: 0, y: 0, width: 300, height: 80))
        window = [hosted(input), input] as NSArray
        input.textView.textStorage.setAttributedString(chatInputStateText(text, attributes: [attribute]))
        refresh(input.textView)
        input.textView.setSelectedRange(NSRange(location: caret, length: 0))
        return input.textView
    }

    private func refresh(_ view: PlatformTextEditor) {
        refreshTextInputAttributes(textView: view, primaryTextColor: .black, accentTextColor: PlatformColor(0x0000ff), baseFontSize: 13, spoilersRevealed: false, availableEmojis: [])
    }

    private func check(_ view: PlatformTextEditor, text: String, emoji: Range<Int>?, line: UInt = #line) {
        refresh(view)
        XCTAssertEqual(view.string, text, line: line)
        XCTAssertEqual(chatTextAttributes(from: view.attributedString()).map(\.range), emoji.map { [$0] } ?? [], line: line)
        for index in 0 ..< view.textStorage.length {
            let color = PlatformColor.attribute(view.textStorage.attribute(.foregroundColor, at: index, effectiveRange: nil))
            XCTAssertEqual(color?.alpha == 0, emoji?.contains(index) == true, "the letter at \(index)", line: line)
        }
    }

    func testLettersTypedAfterACustomEmojiAreVisibleAndNotPartOfIt() {
        let view = editor("a😀b", .animated(1 ..< 3, "😀", 5, nil, nil), caret: 3)
        view.insertText("x", replacementRange: none)
        check(view, text: "a😀xb", emoji: 1 ..< 3)
        view.insertText("y", replacementRange: none)
        check(view, text: "a😀xyb", emoji: 1 ..< 3)
    }

    func testComposedTextAfterACustomEmojiIsNotPartOfItEither() {
        let view = editor("😀", .animated(0 ..< 2, "😀", 5, nil, nil), caret: 2)
        view.setMarkedText("に", selectedRange: NSRange(location: 1, length: 0), replacementRange: none)
        view.setMarkedText("にほ", selectedRange: NSRange(location: 2, length: 0), replacementRange: none)
        view.insertText("日本", replacementRange: none)
        check(view, text: "😀日本", emoji: 0 ..< 2)
    }

    func testNothingIsLeftOfADeletedMentionLinkOrDateInTheNextLetters() {
        for attribute in [ChatTextInputAttribute.uid(0 ..< 5, 7), .url(0 ..< 5, "https://telegram.org"), .date(0 ..< 5, 1_800_000_000)] {
            let view = editor("Alice", attribute, caret: 5)
            view.setSelectedRange(NSRange(location: 0, length: 5))
            view.insertText("", replacementRange: none)
            view.insertText("#", replacementRange: none)
            refresh(view)
            view.insertText("linux", replacementRange: none)
            check(view, text: "#linux", emoji: nil)
        }
    }

    func testNoStyleOfADeletedTextIsLeftForTheNextOne() {
        for style in [ChatTextInputAttribute.bold(0 ..< 5), .italic(0 ..< 5), .underline(0 ..< 5), .strikethrough(0 ..< 5), .spoiler(0 ..< 5)] {
            let view = editor("Alice", style, caret: 5)
            view.setSelectedRange(NSRange(location: 0, length: 5))
            view.insertText("", replacementRange: none)
            refresh(view)
            view.insertText("next", replacementRange: none)
            refresh(view)
            XCTAssertEqual(view.string, "next")
            XCTAssertEqual(chatTextAttributes(from: view.attributedString()), [], "\(style)")
            for key in [NSAttributedString.Key.underlineStyle, .strikethroughStyle] {
                XCTAssertNil(view.textStorage.attribute(key, at: 0, effectiveRange: nil), "\(style)")
            }
        }
    }

    func testALinkStillGrowsWithWhatIsTypedInsideAndAfterIt() {
        for (caret, expected) in [(2, 0 ..< 6), (5, 0 ..< 6)] {
            let view = editor("Alice", .url(0 ..< 5, "https://telegram.org"), caret: caret)
            view.insertText("x", replacementRange: none)
            refresh(view)
            XCTAssertEqual(chatTextAttributes(from: view.attributedString()).map(\.range), [expected])
        }
    }

    func testBoldTextStillGrowsWithWhatIsTypedAfterIt() {
        let view = editor("one two", .bold(0 ..< 3), caret: 3)
        view.insertText("s", replacementRange: none)
        XCTAssertEqual(chatTextAttributes(from: view.attributedString()).map(\.range), [0 ..< 4])
    }
}
