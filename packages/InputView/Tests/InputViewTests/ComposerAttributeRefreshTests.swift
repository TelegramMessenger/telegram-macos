import AppKit
import XCTest
import InputView

final class ComposerAttributeRefreshTests: XCTestCase {
    private func refresh(_ view: NSTextView) {
        refreshTextInputAttributes(textView: view, primaryTextColor: .black, accentTextColor: .blue, baseFontSize: 13, spoilersRevealed: false, availableEmojis: [])
    }

    func testPlainDraftKeepsSelectionAndAppliesTheComposerStyle() {
        let text = NSMutableAttributedString(string: "שלום World")
        let range = NSRange(location: 0, length: text.length)
        let style = NSMutableParagraphStyle()
        style.baseWritingDirection = .rightToLeft
        text.addAttribute(.paragraphStyle, value: style, range: range)
        text.addAttribute(.foregroundColor, value: NSColor.red, range: NSRange(location: 0, length: 2))
        let view = NSTextView(frame: NSMakeRect(0, 0, 300, 80))
        view.textStorage?.setAttributedString(text)
        let selection = NSRange(location: 2, length: 3)
        view.setSelectedRange(selection)

        refresh(view)

        let result = view.attributedString()
        XCTAssertEqual(result.string, text.string)
        XCTAssertEqual(view.selectedRange(), selection)
        for index in [0, text.length - 1] {
            XCTAssertEqual(result.attribute(.foregroundColor, at: index, effectiveRange: nil) as? NSColor, .black)
            XCTAssertEqual((result.attribute(.font, at: index, effectiveRange: nil) as? NSFont)?.pointSize, 13)
            XCTAssertEqual((result.attribute(.paragraphStyle, at: index, effectiveRange: nil) as? NSParagraphStyle)?.baseWritingDirection, .rightToLeft)
        }
    }

    func testQuoteAfterPlainTextStillExpandsToTheWholeLine() {
        let draft = ChatTextInputState(inputText: "first\nsecond", selectionRange: 0 ..< 0, attributes: [.quote(8 ..< 10, false)])
        let view = NSTextView(frame: NSMakeRect(0, 0, 300, 80))
        view.textStorage?.setAttributedString(draft.attributedString())

        refresh(view)

        let quotes = chatTextAttributes(from: view.attributedString()).compactMap { attribute -> Range<Int>? in
            if case let .quote(range, _) = attribute { return range }
            return nil
        }
        XCTAssertEqual(quotes, [6 ..< 12])
    }
}
