import PlatformServices
import XCTest
import Foundation
@testable import InputView
@testable import ChatInputText

class InputMarkedPredictionReplaceTests: XCTestCase {
    private let typed = "Hello, how are you doing today? I wanted to ask you about the wor"
    private let prediction = "ld and everything that happened there yesterday"

    #if os(macOS)
    func testAMarkedPredictionAcceptedWhileTheTextIsReplacedIsIgnored() {
        prepareEditors()
        let input = ChatInputTextView(frame: NSMakeRect(0, 0, 300, 80)), window = hosted(input)
        let textView = input.textView
        textView.textStorage.setAttributedString(NSAttributedString(string: typed, attributes: textView.typingAttributes))
        textView.setSelectedRange(NSMakeRange((typed as NSString).length, 0))
        input.scrollView.window?.makeFirstResponder(input.editorResponder)
        textView.setMarkedText(prediction, selectedRange: NSMakeRange(0, 0), replacementRange: textView.selectedRange())
        input.updateTextContainerInset()
        XCTAssertTrue(textView.hasMarkedText())

        var accepted = 0
        let observer = NotificationCenter.default.addObserver(forName: NSTextStorage.didProcessEditingNotification, object: textView.textStorage, queue: nil) { _ in
            guard accepted == 0 else { return }
            accepted += 1
            textView.unmarkText()
        }
        defer { NotificationCenter.default.removeObserver(observer) }

        let shorter = "Hi"
        let replacement = NSAttributedString(string: shorter, attributes: textView.typingAttributes)
        input.addUndoItem(InputViewUndoItem(was: NSAttributedString(string: typed), be: replacement, wasRange: NSMakeRange((typed as NSString).length, 0), beRange: NSMakeRange(2, 0)))
        input.updateTextContainerInset()
        textView.layoutManager?.ensureLayout(for: textView.textContainer!)

        XCTAssertEqual(accepted, 1)
        XCTAssertEqual(textView.string, shorter)
        XCTAssertEqual(textView.selectedRange(), NSMakeRange(2, 0))
        let marked = textView.markedRange()
        XCTAssertTrue(!textView.hasMarkedText() || NSMaxRange(marked) <= (textView.string as NSString).length, "stale marked range \(marked)")

        textView.insertText("!", replacementRange: textView.selectedRange())
        textView.setMarkedText("abc", selectedRange: NSMakeRange(3, 0), replacementRange: textView.selectedRange())
        textView.unmarkText()
        textView.layoutManager?.ensureLayout(for: textView.textContainer!)
        XCTAssertEqual(textView.string, "Hi!abc")
        XCTAssertFalse(textView.hasMarkedText())
        _ = window
    }

    #endif

    func testAPredictionMarkedAgainWhileTheTextIsClearedIsIgnored() {
        prepareEditors()
        let input = ChatInputTextView(frame: NSMakeRect(0, 0, 300, 80)), window = hosted(input)
        let textView = input.textView
        textView.textStorage.setAttributedString(NSAttributedString(string: typed, attributes: textView.typingAttributes))
        textView.setSelectedRange(NSMakeRange((typed as NSString).length, 0))
        input.scrollView.window?.makeFirstResponder(input.editorResponder)
        textView.setMarkedText(prediction, selectedRange: NSMakeRange(0, 0), replacementRange: textView.selectedRange())
        input.updateTextContainerInset()
        let marked = textView.markedRange()

        var accepted = 0
        let observer = NotificationCenter.default.addObserver(forName: Platform.textSelectionDidChange, object: textView, queue: nil) { _ in
            guard accepted == 0 else { return }
            accepted += 1
            textView.setMarkedText(self.prediction, selectedRange: NSMakeRange(0, 0), replacementRange: marked)
            textView.unmarkText()
        }
        defer { NotificationCenter.default.removeObserver(observer) }

        input.addUndoItem(InputViewUndoItem(was: NSAttributedString(string: typed), be: NSAttributedString(string: ""), wasRange: NSMakeRange((typed as NSString).length, 0), beRange: NSMakeRange(0, 0)))

        XCTAssertEqual(accepted, 1)
        XCTAssertEqual(textView.string, "")
        XCTAssertFalse(textView.hasMarkedText() && textView.markedRange().length > 0)
        #if os(macOS)
        XCTAssertEqual(textView.layoutManager?.numberOfGlyphs, 0)
        XCTAssertEqual(textView.layoutManager?.firstUnlaidCharacterIndex(), 0)
        #endif

        textView.setMarkedText("abc", selectedRange: NSMakeRange(3, 0), replacementRange: textView.selectedRange())
        textView.unmarkText()
        XCTAssertEqual(textView.string, "abc")
        _ = window
    }
}
