#if os(macOS)
import LoomAppKit
#endif
import Colors
import Foundation
import FoundationUtils
import LoomCore
import PlatformServices
import XCTest
@testable import InputView
@testable import ChatInputText

class ComposerMeasurementTests: XCTestCase {
    override func setUp() { prepareEditors() }

    func testQuotesMoveTheirLinesAndStandApart() {
        let layout = ChatInputTextView(frame: NSMakeRect(0, 0, 200, 80)).textView.layout
        let quotes = [false, true].map { TextInputTextQuoteAttribute(collapsed: $0) }
        layout.size = NSMakeSize(200, 1000)
        var paragraphs: [NSRange] = []
        for (line, quote) in [("before", nil), ("a quote that is long enough to wrap into another line", quotes[0]), ("its end", quotes[0]), ("collapsed", quotes[1]), ("after", nil)] {
            let text = NSMutableAttributedString(string: line + "\n", attributes: [.font: LoomFont.normal(.text)])
            if let quote {
                text.addAttribute(TextInputAttributes.quote, value: comparableValue(quote), range: NSMakeRange(0, text.length))
            }
            paragraphs.append(NSMakeRange(layout.text.length, text.length))
            layout.text.append(text)
        }
        layout.complete()
        let bounds = paragraphs.map(layout.lineBounds)
        XCTAssertGreaterThan(bounds[1].height, bounds[2].height * 1.5)
        XCTAssertEqual(bounds.map(\.minX), [-5, 4, 4, 4, -5])
        #if os(macOS)
        XCTAssertEqual(zip(bounds, bounds.dropFirst()).map { ($1.minY - $0.maxY).rounded() }, [8, 0, 8, 0])
        #else
        XCTAssertEqual(zip(bounds, bounds.dropFirst()).map { ($1.minY - $0.maxY).rounded() }, [8, 0, 16, 8])
        #endif
    }

    func testAnUnknownQuoteValueStandsLikePlainText() {
        func place(_ text: String, quote: Any?) -> CGRect {
            let input = ChatInputTextView(frame: NSMakeRect(0, 0, 300, 80))
            let value = NSMutableAttributedString(string: text, attributes: [.font: LoomFont.normal(.text)])
            if let quote {
                value.addAttribute(TextInputAttributes.quote, value: quote, range: NSMakeRange(0, value.length))
            }
            input.attributedText = value
            return input.inputView.layout.lineBounds(of: NSMakeRange(0, value.length - 1))
        }
        for text in ["paste\n", "שלום\n"] {
            let plain = place(text, quote: nil)
            XCTAssertEqual(place(text, quote: 1), plain)
            XCTAssertNotEqual(place(text, quote: comparableValue(TextInputTextQuoteAttribute(collapsed: false))), plain)
        }
    }

    func testLoomHeightAndLineCountMatchIndependentLayoutThroughEditsAndResizes() {
        let input = ChatInputTextView(frame: NSMakeRect(0, 0, 300, 80))
        let view = input.textView
        let storage = view.textStorage
        let width: CGFloat = 186
        input.updateTextLayout(size: NSMakeSize(width, 80))

        func check(_ proposed: CGFloat, line: UInt = #line) {
            let selection = view.selectedRange()
            view.layout.complete()
            let heightOnly = input.loomLayoutMeasurement(forWidth: proposed, countLines: false)
            let full = input.loomLayoutMeasurement(forWidth: proposed, countLines: true)
            let expected = input.textHeightForWidth(proposed)
            XCTAssertEqual(heightOnly.height, expected, line: line)
            XCTAssertEqual(full.height, expected, line: line)
            XCTAssertEqual(view.selectedRange(), selection, line: line)
            XCTAssertEqual(view.layout.size.width, width, line: line)
        }

        check(width)
        let draft = ChatTextInputState(inputText: "Hello 🐋\nאבגדה\n" + String(repeating: "mixed text ", count: 30), selectionRange: 0 ..< 0, attributes: [
            .bold(0 ..< 5), .quote(9 ..< 14, false), .italic(20 ..< 42), .spoiler(53 ..< 59)
        ])
        storage.setAttributedString(textAttributedStringForStateText(chatInputStateText(draft.inputText, attributes: draft.attributes), fontSize: 15, textColor: .black, accentTextColor: PlatformColor(0x0000ff), spoilersRevealed: false))
        view.setSelectedRange(NSRange(location: 6, length: 2))
        check(width)
        check(91)
        check(width)
        view.insertText("two lines\nmore text", replacementRange: view.selectedRange())
        check(width)
        view.setMarkedText("你好", selectedRange: NSMakeRange(2, 0), replacementRange: view.selectedRange())
        check(width)
        XCTAssertTrue(view.hasMarkedText())
        view.unmarkText()
        check(width)
        storage.addAttribute(.font, value: LoomFont.systemFont(ofSize: 35), range: NSRange(location: 0, length: 5))
        check(width)
        #if !os(macOS)
        let before = input.measurementStorageVersion
        #endif
        storage.append(NSAttributedString(string: "\n", attributes: [.font: LoomFont.systemFont(ofSize: 30)]))
        check(width)
        #if !os(macOS)
        XCTAssertEqual(input.measurementStorageVersion, before)
        #endif
        storage.deleteCharacters(in: NSRange(location: 0, length: storage.length))
        check(width)
    }

    func testTextHeightAndLineCountMatchFreshInputViewDuringTypingDelegateAndResizes() {
        final class MeasureDelegate: TestInputHost {
            let width: CGFloat = 186
            var observed: [(CGFloat, Int, CGFloat, Int)] = []

            override func chatInputTextViewDidUpdateText() {
                guard let input else { return }
                let h = input.textHeightForWidth(width)
                let lm = input.loomLayoutMeasurement(forWidth: width, countLines: true)
                let reference = ChatInputTextView(frame: NSMakeRect(0, 0, width, 80))
                reference.attributedText = input.attributedText
                reference.updateLayout(size: NSMakeSize(width, 80), textHeight: 80)
                let refHeight = reference.textHeightForWidth(width + 1) == 0 ? 0 : reference.textHeightForWidth(width)
                let refLines = reference.loomLayoutMeasurement(forWidth: width, countLines: true).lineCount
                observed.append((h, lm.lineCount, refHeight, refLines))
                XCTAssertEqual(h, lm.height)
            }
        }

        let delegate = MeasureDelegate(), width = delegate.width
        let input = ChatInputTextView(frame: NSMakeRect(0, 0, width, 80))
        delegate.input = input
        input.delegate = delegate
        input.updateLayout(size: NSMakeSize(width, 80), textHeight: input.textHeightForWidth(width))

        let draft = ChatTextInputState(inputText: "Quote line\n" + String(repeating: "hello world ", count: 20), selectionRange: 0 ..< 0, attributes: [
            .quote(0 ..< 10, false), .bold(11 ..< 25)
        ])
        input.attributedText = textAttributedStringForStateText(chatInputStateText(draft.inputText, attributes: draft.attributes), fontSize: 13, textColor: .black, accentTextColor: PlatformColor(0x0000ff), spoilersRevealed: false)
        input.updateLayout(size: NSMakeSize(width, 80), textHeight: input.textHeightForWidth(width))
        input.selectedRange = NSMakeRange(input.attributedText.length, 0)

        for piece in ["a", "b", "c", "\n", "d", " more words to wrap onto another line"] {
            input.textView.insertText(piece, replacementRange: input.selectedRange)
        }
        XCTAssertEqual(delegate.observed.count, 6)
        for (h, lines, refH, refLines) in delegate.observed {
            XCTAssertEqual(h, refH)
            XCTAssertEqual(lines, refLines)
        }
        XCTAssertEqual(input.textHeightForWidth(width), input.textHeightForWidth(width))
        let narrow = ChatInputTextView(frame: NSMakeRect(0, 0, 95, 80))
        narrow.attributedText = input.attributedText
        XCTAssertEqual(input.textHeightForWidth(95), narrow.textHeightForWidth(95))
    }
}
