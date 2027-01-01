import XCTest
import AppKit
@testable import InputView

private final class StateEchoingInputHost: ChatInputTextViewDelegate {
    weak var input: ChatInputTextView?
    var textUpdates = 0
    var importPasteboard: ((NSPasteboard) -> Bool)?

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
    func inputViewProcessEnter(_ theEvent: NSEvent) -> Bool { false }
    func inputViewMaybeClosed() -> Bool { false }
    func inputViewProcessPastepoard(_ pboard: NSPasteboard) -> Bool {
        importPasteboard?(pboard) ?? false
    }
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

    func testDroppedFileUsesAttachmentHandlerWithoutEditingDraft() throws {
        let draft = "Two examples, shown here"
        let host = StateEchoingInputHost()
        let (input, window) = makeInput(draft, host: host)
        defer { window.orderOut(nil) }
        let editor = input.textView
        let insertion = NSRange(location: 12, length: 0)
        editor.setSelectedRange(insertion)
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let file = URL(fileURLWithPath: "/tmp/1.png")
        XCTAssertTrue(board.writeObjects([file as NSURL]))
        let type = try XCTUnwrap(editor.preferredPasteboardType(from: board.types ?? [], restrictedToTypesFrom: nil))
        var imports = 0
        host.importPasteboard = { pasteboard in
            imports += 1
            XCTAssertEqual(pasteboard.string(forType: .fileURL), file.absoluteString)
            return true
        }

        XCTAssertTrue(editor.readSelection(from: board, type: type))
        XCTAssertEqual(imports, 1)
        XCTAssertEqual(editor.string, draft)
        XCTAssertEqual(editor.selectedRange(), insertion)
    }

    func testRejectedFileDropDoesNotInsertItsPath() {
        let host = StateEchoingInputHost()
        let (input, window) = makeInput("draft", host: host)
        defer { window.orderOut(nil) }
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        XCTAssertTrue(board.writeObjects([URL(fileURLWithPath: "/tmp/1.png") as NSURL]))
        host.importPasteboard = { _ in false }

        XCTAssertFalse(input.textView.readSelection(from: board, type: .fileURL))
        XCTAssertEqual(input.textView.string, "draft")
    }

    func testDroppedPathAsPlainTextStaysText() {
        let host = StateEchoingInputHost()
        let (input, window) = makeInput("draft", host: host)
        defer { window.orderOut(nil) }
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        XCTAssertTrue(board.setString("/tmp/1.png", forType: .string))
        host.importPasteboard = { _ in
            XCTFail("A path string is not a file drop")
            return false
        }

        XCTAssertTrue(input.textView.readSelection(from: board, type: .string))
        XCTAssertEqual(input.textView.string, "draft/tmp/1.png")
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
