#if os(macOS)
import LoomAppKit
#else
import struct LoomUI.LoomImage
#endif
import Colors
import Foundation
import FoundationUtils
import LoomUI
import PlatformServices
import XCTest
@testable import InputView
@testable import ChatInputText

class TestInputHost: ChatInputTextViewDelegate {
    weak var input: ChatInputTextView?

    func chatInputTextViewDidUpdateText() {}
    func chatInputTextViewDidChangeSelection(dueToEditing: Bool) {}
    func chatInputTextViewDidBeginEditing() {}
    func chatInputTextViewDidFinishEditing() {}
    func chatInputTextView(shouldChangeTextIn range: NSRange, replacementText text: String) -> Bool { true }
    func inputTextCanTransform() -> Bool { false }
    func inputTextSimpleTransform() -> Bool { false }
    func inputApplyTransform(_ reason: InputViewTransformReason) {}
    func inputViewIsEnabled(_ event: PlatformInputEvent) -> Bool { true }
    func inputViewProcessFormat(_ event: PlatformInputEvent) -> Bool { false }
    func inputViewProcessEnter(_ theEvent: PlatformInputEvent) -> Bool { false }
    func inputViewMaybeClosed() -> Bool { false }
    let acceptsPastedImages = true
    func inputViewProcessPastepoard(_ pboard: PlatformPasteboard) -> Bool { false }
    func inputViewCopyAttributedString(_ attributedString: NSAttributedString) -> Bool { false }
    func inputViewRevealSpoilers() {}
    func inputViewResponderDidUpdate() {}
    func inputTextCanTranslate() -> Bool { false }
    func inputTextTranslateLockIcon() -> LoomImage? { nil }
    func inputTextTranslateSelected() {}
    func inputTextShowMenu(_ items: [PlatformTextMenuItem], commands: [PlatformTextCommand], event: PlatformInputEvent) -> Bool { false }
}

final class StateEchoingInputHost: TestInputHost {
    var textUpdates = 0

    override func chatInputTextViewDidUpdateText() {
        textUpdates += 1
        guard let input else { return }
        input.replaceContent(NSAttributedString(attributedString: input.textView.attributedString()), selectedRange: input.textView.selectedRange())
    }
}

class InputReentrantEditTests: XCTestCase {
    private let typed = "Hello, how are you doing today? I wanted to ask you about the wor"
    private let restored = String(repeating: "Lorem ipsum dolor sit amet, consectetur adipiscing elit.\n", count: 6)

    private func makeInput(_ text: String, host: StateEchoingInputHost?) -> (ChatInputTextView, AnyObject) {
        prepareEditors()
        let input = ChatInputTextView(frame: NSMakeRect(0, 0, 300, 80)), window = hosted(input)
        input.textView.textStorage.setAttributedString(NSAttributedString(string: text, attributes: input.textView.typingAttributes))
        input.textView.setSelectedRange(NSMakeRange((text as NSString).length, 0))
        input.updateTextContainerInset()
        host?.input = input
        input.delegate = host
        return (input, window)
    }

    private func replaceWhileAPredictionIsAccepted(host: StateEchoingInputHost?) -> (ChatInputTextView, Int) {
        let (input, window) = makeInput(typed, host: host)
        let textView = input.textView
        let restoredLength = (restored as NSString).length
        var nestedInsertions = 0
        let observer = NotificationCenter.default.observe([Platform.textSelectionDidChange], object: textView) {
            guard nestedInsertions == 0 else { return }
            nestedInsertions += 1
            textView.insertText("world", replacementRange: NSMakeRange(0, restoredLength))
        }
        defer { observer.cancel() }

        let replacement = NSAttributedString(string: restored, attributes: textView.typingAttributes)
        input.replaceContent(replacement, selectedRange: NSMakeRange(restoredLength, 0))
        _ = window
        return (input, nestedInsertions)
    }

    func testAPredictionAcceptedWhileAnUndoItemReplacesTheTextIsIgnored() {
        let (input, nestedInsertions) = replaceWhileAPredictionIsAccepted(host: nil)
        XCTAssertEqual(nestedInsertions, 1)
        XCTAssertEqual(input.textView.string, restored)
        XCTAssertEqual(input.textView.selectedRange(), NSMakeRange((restored as NSString).length, 0))
    }

    func testAPredictionAcceptedWhileTheHostReplacesTheTextIsIgnored() {
        let host = StateEchoingInputHost()
        let (input, nestedInsertions) = replaceWhileAPredictionIsAccepted(host: host)
        XCTAssertEqual(nestedInsertions, 1)
        XCTAssertEqual(host.textUpdates, 0)
        XCTAssertEqual(input.textView.string, restored)
    }

    func testAnEditRangeBeyondTheTextIsRefused() {
        let (input, window) = makeInput("Hello", host: StateEchoingInputHost())
        let textView = input.textView
        XCTAssertFalse(textView.shouldChangeText(in: NSMakeRange(2, 10), replacementString: "x"))
        XCTAssertFalse(textView.shouldChangeText(in: NSMakeRange(8, 0), replacementString: "x"))
        XCTAssertTrue(textView.shouldChangeText(in: NSMakeRange(5, 0), replacementString: "!"))
        XCTAssertEqual(textView.string, "Hello")
        _ = window
    }
}
