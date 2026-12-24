import XCTest
import AppKit
@testable import InputView

private final class StateEchoingInputHost: ChatInputTextViewDelegate {
    weak var input: ChatInputTextView?
    var textUpdates = 0
    var processEnter: (NSEvent) -> Bool = { _ in false }

    func chatInputTextViewDidUpdateText() {
        textUpdates += 1
        guard let input else { return }
        let current = NSAttributedString(attributedString: input.textView.attributedString())
        input.addUndoItem(InputViewUndoItem(was: current, be: current, wasRange: input.textView.selectedRange(), beRange: input.textView.selectedRange()))
    }
    func chatInputTextViewDidChangeSelection(dueToEditing: Bool) {}
    func chatInputTextViewDidBeginEditing() {}
    func chatInputTextViewDidFinishEditing() {}
    func chatInputTextView(shouldChangeTextIn range: NSRange, replacementText text: String) -> Bool { true }
    func inputTextCanTransform() -> Bool { false }
    func inputTextSimpleTransform() -> Bool { false }
    func inputApplyTransform(_ reason: InputViewTransformReason) {}
    func inputViewIsEnabled(_ event: NSEvent) -> Bool { true }
    func inputViewProcessEnter(_ theEvent: NSEvent) -> Bool { processEnter(theEvent) }
    func inputViewMaybeClosed() -> Bool { false }
    func inputViewProcessPastepoard(_ pboard: NSPasteboard) -> Bool { false }
    func inputViewCopyAttributedString(_ attributedString: NSAttributedString) -> Bool { false }
    func inputViewRevealSpoilers() {}
    func inputViewResponderDidUpdate() {}
}

final class InputReentrantEditTests: XCTestCase {
    private let typed = "Hello, how are you doing today? I wanted to ask you about the wor"
    private let restored = String(repeating: "Lorem ipsum dolor sit amet, consectetur adipiscing elit.\n", count: 6)

    private func makeInput(_ text: String, host: StateEchoingInputHost?) -> (ChatInputTextView, NSWindow) {
        let window = NSWindow(contentRect: NSMakeRect(0, 0, 300, 80), styleMask: [.titled], backing: .buffered, defer: false)
        let input = ChatInputTextView(frame: NSMakeRect(0, 0, 300, 80))
        window.contentView?.addSubview(input)
        input.textView.textStorage?.setAttributedString(NSAttributedString(string: text, attributes: input.textView.typingAttributes))
        input.textView.setSelectedRange(NSMakeRange((text as NSString).length, 0))
        input.textView.updateTextContainerInset()
        host?.input = input
        input.delegate = host
        return (input, window)
    }

    private func withMarkedInput(_ marked: String, modifiers: NSEvent.ModifierFlags = [], test: (InputTextView, StateEchoingInputHost, NSEvent) -> Void) throws {
        let (input, window) = makeInput("", host: nil)
        let host = StateEchoingInputHost()
        input.delegate = host
        let view = input.textView
        window.makeFirstResponder(view)
        view.setMarkedText(marked, selectedRange: NSMakeRange(marked.utf16.count, 0), replacementRange: view.selectedRange())
        XCTAssertTrue(view.hasMarkedText())
        let event = try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: 1,
            windowNumber: window.windowNumber, context: nil, characters: "\r",
            charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 0x24
        ))
        test(view, host, event)
    }

    func testReturnForwardedAfterHangulCommitSendsOnce() throws {
        try withMarkedInput("녀") { view, host, event in
            var sent: [String] = []
            host.processEnter = { key in
                XCTAssertTrue(key === event)
                XCTAssertFalse(view.hasMarkedText())
                sent.append(view.string)
                return true
            }
            view.handleKeyDown(event) {
                view.insertText("녕", replacementRange: view.markedRange())
                view.insertNewline(nil)
                XCTAssertTrue(sent.isEmpty)
            }
            XCTAssertEqual(sent, ["녕"])
            XCTAssertEqual(view.string, "녕")
        }
    }

    func testReturnConsumedByCandidateConfirmationDoesNotSend() throws {
        try withMarkedInput("かな") { view, host, event in
            host.processEnter = { _ in
                XCTFail("Confirmation must stay with the input method")
                return true
            }
            view.handleKeyDown(event) {
                view.insertText("仮名", replacementRange: view.markedRange())
            }
            XCTAssertEqual(view.string, "仮名")
            view.insertNewline(nil)
            XCTAssertEqual(view.string, "仮名\n")
        }
    }

    func testForwardedReturnInsertsOneNewlineWhenDelegateDeclinesSend() throws {
        try withMarkedInput("한") { view, host, event in
            var calls = 0
            host.processEnter = { _ in
                calls += 1
                return false
            }
            view.handleKeyDown(event) {
                view.unmarkText()
                view.insertNewline(nil)
            }
            XCTAssertEqual(calls, 1)
            XCTAssertEqual(view.string, "한\n")
        }
    }

    func testShiftReturnDuringCompositionStaysWithAppKit() throws {
        try withMarkedInput("한", modifiers: .shift) { view, host, event in
            host.processEnter = { _ in
                XCTFail("Shift-Return should not send")
                return true
            }
            view.handleKeyDown(event) {
                view.unmarkText()
                view.insertNewline(nil)
            }
            XCTAssertEqual(view.string, "한\n")
        }
    }

    private func replaceWhileAPredictionIsAccepted(host: StateEchoingInputHost?) -> (ChatInputTextView, Int) {
        let (input, window) = makeInput(typed, host: host)
        let textView = input.textView
        let restoredLength = (restored as NSString).length
        var nestedInsertions = 0
        let observer = NotificationCenter.default.addObserver(forName: NSTextView.didChangeSelectionNotification, object: textView, queue: nil) { _ in
            guard nestedInsertions == 0 else { return }
            nestedInsertions += 1
            textView.insertText("world", replacementRange: NSMakeRange(0, restoredLength))
        }
        defer { NotificationCenter.default.removeObserver(observer) }

        let replacement = NSAttributedString(string: restored, attributes: textView.typingAttributes)
        input.addUndoItem(InputViewUndoItem(was: NSAttributedString(string: typed), be: replacement, wasRange: NSMakeRange((typed as NSString).length, 0), beRange: NSMakeRange(restoredLength, 0)))
        textView.updateTextContainerInset()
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
        XCTAssertNotNil(textView.undoManager)
        XCTAssertTrue(textView.allowsUndo)
        XCTAssertFalse(textView.shouldChangeText(in: NSMakeRange(2, 10), replacementString: "x"))
        XCTAssertFalse(textView.shouldChangeText(in: NSMakeRange(8, 0), replacementString: "x"))
        XCTAssertTrue(textView.shouldChangeText(in: NSMakeRange(5, 0), replacementString: "!"))
        XCTAssertEqual(textView.string, "Hello")
        _ = window
    }
}
