#if os(macOS)
import LoomAppKit
#endif
import Colors
import Foundation
import FoundationUtils
import LoomCore
import LoomUI
import PlatformServices
import XCTest
@testable import InputView
@testable import ChatInputText

class ComposerMeasurementTests: XCTestCase {
    override func setUp() { prepareEditors() }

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
        storage.setAttributedString(textAttributedStringForStateText(chatInputStateText(draft.inputText, attributes: draft.attributes), fontSize: 15, textColor: .black, accentTextColor: PlatformColor(0x0000ff), spoilersRevealed: false, availableEmojis: []))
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
        storage.append(NSAttributedString(string: "\n", attributes: [.font: LoomFont.systemFont(ofSize: 30)]))
        check(width)
        storage.deleteCharacters(in: NSRange(location: 0, length: storage.length))
        check(width)
    }

    func testTextHeightAndLineCountMatchFreshInputViewDuringTypingDelegateAndResizes() {
        final class MeasureDelegate: NSObject, ChatInputTextViewDelegate {
            weak var input: ChatInputTextView?
            let width: CGFloat
            var observed: [(CGFloat, Int, CGFloat, Int)] = []

            init(input: ChatInputTextView, width: CGFloat) {
                self.input = input
                self.width = width
            }

            func chatInputTextViewDidUpdateText() {
                guard let input else { return }
                let h = input.textHeightForWidth(width)
                let lm = input.loomLayoutMeasurement(forWidth: width, countLines: true)
                let reference = ChatInputTextView(frame: NSMakeRect(0, 0, width, 80))
                reference.attributedText = input.attributedText
                reference.updateLayout(size: NSMakeSize(width, 80), textHeight: 80, transition: .immediate)
                let refHeight = reference.textHeightForWidth(width + 1) == 0 ? 0 : reference.textHeightForWidth(width)
                let refLines = reference.loomLayoutMeasurement(forWidth: width, countLines: true).lineCount
                observed.append((h, lm.lineCount, refHeight, refLines))
                XCTAssertEqual(h, lm.height)
            }
            func chatInputTextViewDidChangeSelection(dueToEditing: Bool) {}
            func chatInputTextViewDidBeginEditing() {}
            func chatInputTextViewDidFinishEditing() {}
            func chatInputTextView(shouldChangeTextIn range: NSRange, replacementText text: String) -> Bool { true }
            func inputTextCanTransform() -> Bool { false }
            func inputTextSimpleTransform() -> Bool { false }
            func inputApplyTransform(_ reason: InputViewTransformReason) {}
            func inputViewIsEnabled(_ event: PlatformInputEvent) -> Bool { true }
            func inputViewProcessEnter(_ theEvent: PlatformInputEvent) -> Bool { false }
            func inputViewMaybeClosed() -> Bool { false }
            let acceptsPastedImages = false
            func inputViewProcessPastepoard(_ pboard: PlatformPasteboard) -> Bool { false }
            func inputViewCopyAttributedString(_ attributedString: NSAttributedString) -> Bool { false }
            func inputViewRevealSpoilers() {}
            func inputViewResponderDidUpdate() {}
            func inputTextCanTranslate() -> Bool { false }
            func inputTextTranslateLockIcon() -> LoomImage? { nil }
            func inputTextTranslateSelected() {}
            func inputTextShowMenu(_ items: [PlatformTextMenuItem], commands: [PlatformTextCommand], event: PlatformInputEvent) -> Bool { false }
        }

        let width: CGFloat = 186
        let input = ChatInputTextView(frame: NSMakeRect(0, 0, width, 80))
        let delegate = MeasureDelegate(input: input, width: width)
        input.delegate = delegate
        input.updateLayout(size: NSMakeSize(width, 80), textHeight: input.textHeightForWidth(width), transition: .immediate)

        let draft = ChatTextInputState(inputText: "Quote line\n" + String(repeating: "hello world ", count: 20), selectionRange: 0 ..< 0, attributes: [
            .quote(0 ..< 10, false), .bold(11 ..< 25)
        ])
        input.attributedText = textAttributedStringForStateText(chatInputStateText(draft.inputText, attributes: draft.attributes), fontSize: 13, textColor: .black, accentTextColor: PlatformColor(0x0000ff), spoilersRevealed: false, availableEmojis: [])
        input.updateLayout(size: NSMakeSize(width, 80), textHeight: input.textHeightForWidth(width), transition: .immediate)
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
        XCTAssertEqual(input.textHeightForWidth(95), ChatInputTextView(frame: NSMakeRect(0, 0, 95, 80)).also {
            $0.attributedText = input.attributedText
        }.textHeightForWidth(95))
    }
}

private extension ChatInputTextView {
    func also(_ configure: (ChatInputTextView) -> Void) -> ChatInputTextView {
        configure(self)
        return self
    }
}
