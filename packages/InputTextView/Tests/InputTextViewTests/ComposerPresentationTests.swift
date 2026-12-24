import Colors
import AppKit
@testable import ChatInputText
@testable import InputView
import XCTest
@testable import InputTextView

final class ComposerPresentationTests: XCTestCase {
    override func setUp() {
        super.setUp()
        UITestBootstrap.install()
    }

    func testDirectSessionMountKeepsTheNativeDelegateAndFormattingUndo() throws {
        let editor = InputEditingSession(size: NSSize(width: 300, height: 80))
        XCTAssertNil(editor.scrollView.superview)
        XCTAssertIdentical(editor.view.delegate, editor)
        let nativeEditor = editor.inputView
        let draft = ChatTextInputState(inputText: "a😀b", selectionRange: 1 ..< 3, attributes: [.bold(1 ..< 3)])
        editor.set(draft)
        editor.view.removeAllUndoActions()

        let surface = try XCTUnwrap(editor.makeLoomSurface())
        XCTAssertIdentical(editor.scrollView.superview, surface)
        XCTAssertIdentical(editor.inputView, nativeEditor)
        XCTAssertEqual(editor.selectedRange, NSRange(draft.selectionRange))
        editor.inputApplyTransform(.clear)
        XCTAssertTrue(editor.inputTextState.attributes.isEmpty)
        try XCTUnwrap(nativeEditor.undoManager).undo()
        XCTAssertEqual(editor.interactions.presentation, draft.textInputState())

        let moved = InputEditingSession(size: surface.bounds.size)
        let firstSurface = try XCTUnwrap(moved.makeLoomSurface())
        XCTAssertIdentical(moved.scrollView.superview, firstSurface)
        moved.set(draft)
        XCTAssertEqual(moved.inputTextState, editor.inputTextState)

        let secondSurface = try XCTUnwrap(moved.makeLoomSurface())
        XCTAssertIdentical(moved.scrollView.superview, secondSurface)
        XCTAssertIdentical(moved.view.delegate, moved)
        XCTAssertEqual(moved.inputTextState, draft.textInputState())
    }

    func testUndoAndRedoPublishFormattingBeforeTheNextEdit() throws {
        let editor = InputEditingSession(size: NSMakeSize(300, 80))
        let draft = ChatTextInputState(inputText: "a😀b", selectionRange: 1 ..< 3, attributes: [.bold(1 ..< 3)])
        editor.set(draft)
        editor.view.removeAllUndoActions()
        let undo = try XCTUnwrap(editor.inputView.undoManager)
        var updates = [Updated_ChatTextInputState]()
        editor.interactions.inputDidUpdate = { updates.append($0) }
        editor.inputApplyTransform(.clear)
        let plain = editor.inputTextState
        XCTAssertTrue(plain.attributes.isEmpty)

        undo.undo()

        XCTAssertEqual(editor.inputTextState, draft.textInputState())
        XCTAssertEqual(editor.interactions.presentation, editor.inputTextState)
        XCTAssertEqual(updates, [plain, draft.textInputState()])

        undo.redo()

        XCTAssertEqual(editor.inputTextState, plain)
        XCTAssertEqual(editor.interactions.presentation, plain)
        XCTAssertEqual(updates, [plain, draft.textInputState(), plain])
        XCTAssertEqual(editor.selectedRange, NSRange(draft.selectionRange))
    }

    func testGroupedUndoPublishesOnlyTheRestoredDraftAndSelection() throws {
        let editor = InputEditingSession(size: NSMakeSize(300, 80))
        let draft = ChatTextInputState(inputText: "a😀b", selectionRange: 1 ..< 3, attributes: [.bold(1 ..< 3)])
        editor.set(draft)
        editor.view.removeAllUndoActions()
        let undo = try XCTUnwrap(editor.inputView.undoManager)
        undo.groupsByEvent = false
        undo.beginUndoGrouping()
        editor.inputApplyTransform(.clear)
        editor.insertText(Updated_ChatTextInputState(string: "other"))
        undo.endUndoGrouping()
        let replacement = editor.inputTextState
        var updates = [Updated_ChatTextInputState]()
        editor.interactions.inputDidUpdate = { updates.append($0) }

        undo.undo()
        XCTAssertEqual(updates, [draft.textInputState()])
        XCTAssertEqual(editor.interactions.presentation, editor.inputTextState)
        XCTAssertEqual(editor.selectedRange, NSRange(draft.selectionRange))
        undo.redo()
        XCTAssertEqual(updates, [draft.textInputState(), replacement])
        XCTAssertEqual(editor.interactions.presentation, editor.inputTextState)
        XCTAssertEqual(editor.selectedRange, NSRange(replacement.selectionRange))
    }

    func testNewlineReplacesSelectedListTextAndUndoRestoresIt() throws {
        let event = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .shift, timestamp: 0, windowNumber: 0, context: nil, characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36))
        for prefix in ["• keep ", "3. keep "] {
            let editor = InputEditingSession(size: NSMakeSize(300, 80))
            editor.interactions.processEnter = { _ in false }
            let selected = "remove😀"
            let text = prefix + selected + "tail"
            let range = prefix.utf16.count ..< (prefix + selected).utf16.count
            editor.set(ChatTextInputState(inputText: text, selectionRange: range, attributes: [.bold(0 ..< 1)]))
            editor.view.removeAllUndoActions()
            editor.inputView.native.view.keyDown(with: event)

            XCTAssertEqual(editor.string(), prefix + "\ntail")
            XCTAssertEqual(editor.selectedRange, NSMakeRange(prefix.utf16.count + 1, 0))
            XCTAssertEqual(editor.interactions.presentation.string, editor.string())
            XCTAssertEqual(chatTextAttributes(from: editor.inputView.attributedString()), [.bold(0 ..< 1)])
            let undo = try XCTUnwrap(editor.inputView.undoManager)
            undo.undo()
            XCTAssertEqual(editor.string(), text)
            XCTAssertEqual(editor.selectedRange, NSRange(range))
        }
    }

    func testNativeEditPublishesFormattedTextAndSelectionToAnotherComposer() throws {
        let interactions = TextView_Interactions()
        let editor = InputEditingSession(size: NSMakeSize(300, 80), interactions: interactions)
        let other = InputEditingSession(size: NSMakeSize(300, 80), interactions: interactions)
        let draft = ChatTextInputState(inputText: "link hide", selectionRange: 0 ..< 0, attributes: [
            .url(0 ..< 4, "https://example.org"), .spoiler(5 ..< 9)
        ])
        let storage = try XCTUnwrap(editor.inputView.textStorage)
        storage.setAttributedString(chatInputStateText(draft.inputText, attributes: draft.attributes))
        editor.inputView.setSelectedRange(NSRange(location: 1, length: 2))
        var updates = [Updated_ChatTextInputState]()
        interactions.inputDidUpdate = { updates.append($0) }
        editor.chatInputTextViewDidUpdateText()
        XCTAssertEqual(updates.count, 2)
        XCTAssertEqual(interactions.presentation.selectionRange, 1 ..< 3)
        XCTAssertEqual(interactions.presentation.attributes, draft.attributes)
        for view in [editor, other] {
            XCTAssertEqual(view.inputView.string, draft.inputText)
            XCTAssertEqual(view.inputView.selectedRange(), NSRange(location: 1, length: 2))
            XCTAssertEqual(view.inputView.attributedString().attribute(.foregroundColor, at: 5, effectiveRange: nil) as? NSColor, PlatformColor.clear.nsColor)
        }
        editor.inputView.setSelectedRange(NSRange(location: 7, length: 0))
        editor.chatInputTextViewDidChangeSelection(dueToEditing: false)
        XCTAssertEqual(interactions.presentation.selectionRange, 7 ..< 7)
        XCTAssertEqual(editor.inputView.selectedRange(), NSRange(location: 7, length: 0))
        XCTAssertEqual(other.inputView.selectedRange(), NSRange(location: 7, length: 0))
        XCTAssertEqual(updates.count, 4)
    }

    func testSelectionCommandsMoveTheNativeCaretWithoutReplacingTheDraft() throws {
        let editor = InputEditingSession(size: NSMakeSize(300, 80))
        let draft = ChatTextInputState(inputText: "a😀b", selectionRange: 1 ..< 3, attributes: [.bold(1 ..< 3)])
        editor.set(draft)
        let storage = try XCTUnwrap(editor.inputView.textStorage)
        editor.view.removeAllUndoActions()

        editor.selectAll()
        XCTAssertEqual(editor.selectedRange, NSRange(location: 0, length: 4))
        editor.setToEnd()
        XCTAssertEqual(editor.selectedRange, NSRange(location: 4, length: 0))
        editor.set(draft)
        XCTAssertEqual(editor.selectedRange, NSRange(location: 1, length: 2))
        XCTAssertEqual(storage.string, draft.inputText)
        XCTAssertEqual(chatTextAttributes(from: storage), draft.attributes)
        XCTAssertFalse(editor.inputView.undoManager?.canUndo ?? false)
    }

    func testSelectionUpdatesCheckLiveFormattingAndPublishTheAppliedRange() throws {
        let editor = InputEditingSession(size: NSMakeSize(300, 80))
        let draft = ChatTextInputState(inputText: "link hide", selectionRange: 4 ..< 4, attributes: [
            .url(0 ..< 4, "https://example.org"), .spoiler(5 ..< 9)
        ])
        editor.set(draft)
        let storage = try XCTUnwrap(editor.inputView.textStorage)
        editor.view.removeAllUndoActions()
        var selections = [NSRange]()
        editor.interactions.inputDidUpdate = { [weak editor] _ in
            if let editor { selections.append(editor.selectedRange) }
        }
        storage.addAttribute(.foregroundColor, value: PlatformColor(0xff0000).nsColor, range: NSRange(location: 5, length: 4))
        editor.selectAll()
        XCTAssertEqual(storage.attribute(.foregroundColor, at: 5, effectiveRange: nil) as? NSColor, PlatformColor.clear.nsColor)
        XCTAssertFalse(editor.inputView.undoManager?.canUndo ?? false)
        storage.setAttributedString(NSAttributedString(string: draft.inputText))
        editor.setToEnd()
        XCTAssertEqual(chatTextAttributes(from: storage), draft.attributes)
        XCTAssertEqual(selections, [NSRange(location: 0, length: 9), NSRange(location: 9, length: 0)])
        XCTAssertTrue(editor.inputView.undoManager?.canUndo ?? false)
    }

    func testNestedReplacementAndLaterExternalChangesReachTheEditor() {
        let interactions = TextView_Interactions()
        let editor = InputEditingSession(size: NSMakeSize(300, 80), interactions: interactions)
        var updates = [String]()
        interactions.inputDidUpdate = { [weak interactions] state in
            updates.append(state.string)
            if state.string == "typed" {
                interactions?.update { _ in
                    Updated_ChatTextInputState(string: "replacement", selectionRange: 2 ..< 6)
                }
            }
        }
        editor.inputView.insertText("typed", replacementRange: NSRange(location: 0, length: 0))
        XCTAssertEqual(updates, ["typed", "replacement"])
        XCTAssertEqual(editor.inputView.string, "replacement")
        XCTAssertEqual(editor.inputView.selectedRange(), NSRange(location: 2, length: 4))
        editor.set(ChatTextInputState(inputText: "next", selectionRange: 4 ..< 4, attributes: [.bold(0 ..< 4)]))
        XCTAssertEqual(editor.inputView.string, "next")
        XCTAssertEqual(chatTextAttributes(from: editor.inputView.attributedString()), [.bold(0 ..< 4)])
        XCTAssertEqual(updates, ["typed", "replacement", "next"])
    }

    func testAttachingToAnExistingDraftRestoresContentAndCaretWithoutEditing() {
        let first = InputEditingSession(size: NSMakeSize(300, 80))
        let draft = ChatTextInputState(inputText: "a😀b", selectionRange: 1 ..< 3, attributes: [.bold(1 ..< 3)])
        first.set(draft)
        var updates = 0
        first.interactions.inputDidUpdate = { _ in updates += 1 }
        let editor = InputEditingSession(size: NSMakeSize(300, 80), interactions: first.interactions)
        editor.set(draft)
        XCTAssertEqual(editor.string(), draft.inputText)
        XCTAssertEqual(editor.selectedRange, NSRange(location: 1, length: 2))
        XCTAssertEqual(chatTextAttributes(from: editor.inputView.attributedString()), draft.attributes)
        XCTAssertFalse(editor.inputView.undoManager?.canUndo ?? false)

        var moved = draft.textInputState()
        moved.selectionRange = 4 ..< 4
        let second = TextView_Interactions(presentation: moved)
        second.inputDidUpdate = { _ in updates += 1 }
        editor.interactions = second
        XCTAssertEqual(editor.selectedRange, NSRange(location: 4, length: 0))
        XCTAssertEqual(updates, 0)
        first.set(ChatTextInputState(inputText: "elsewhere", selectionRange: 0 ..< 0, attributes: []))
        XCTAssertEqual(editor.string(), draft.inputText)
        XCTAssertEqual(updates, 1)
        editor.interactions = TextView_Interactions()
        XCTAssertTrue(editor.isEmpty)
        XCTAssertEqual(editor.selectedRange, NSRange(location: 0, length: 0))
        XCTAssertFalse(editor.inputView.undoManager?.canUndo ?? false)
    }

    func testDraftReadsKeepOverlappingFormattingAcrossNativeStyleAndSelectionChanges() throws {
        let editor = InputEditingSession(size: NSMakeSize(300, 80))
        let storage = try XCTUnwrap(editor.inputView.textStorage)
        let text = String(repeating: "😀 Cafe\u{301} ", count: 40)
        let end = text.utf16.count
        let draft = ChatTextInputState(inputText: text, selectionRange: 0 ..< 0, attributes: [
            .bold(0 ..< end), .italic(3 ..< end - 1), .spoiler(end - 9 ..< end - 7)
        ])
        storage.setAttributedString(chatInputStateText(draft.inputText, attributes: draft.attributes))
        editor.inputView.setSelectedRange(NSRange(location: end - 9, length: 2))
        let first = editor.inputTextState
        storage.setAttributes([.foregroundColor: PlatformColor(0xff0000).nsColor], range: NSRange(location: 0, length: end))
        editor.inputView.setSelectedRange(NSRange(location: end, length: 0))
        let second = editor.inputTextState
        XCTAssertEqual(first.selectionRange, end - 9 ..< end - 7)
        XCTAssertEqual(first.attributes, draft.textInputState().attributes)
        XCTAssertEqual(second.selectionRange, end ..< end)
        XCTAssertEqual(second, Updated_ChatTextInputState(string: text))
    }

    func testDraftReadsSeeNativeEditsBeforePublicationAndReturnIndependentSnapshots() throws {
        let editor = InputEditingSession(size: NSMakeSize(300, 80))
        let storage = try XCTUnwrap(editor.inputView.textStorage)
        XCTAssertTrue(editor.isEmpty)
        let draft = ChatTextInputState(inputText: "e\u{301}😀\ntail", selectionRange: 2 ..< 4, attributes: [
            .animated(2 ..< 4, "😀", 123, nil, nil), .spoiler(5 ..< 9)
        ])
        storage.setAttributedString(chatInputStateText(draft.inputText, attributes: draft.attributes))
        storage.addAttribute(.foregroundColor, value: PlatformColor(0xff0000).nsColor, range: NSRange(location: 0, length: 2))
        editor.inputView.setSelectedRange(NSRange(location: 2, length: 2))
        XCTAssertTrue(editor.interactions.presentation.string.isEmpty)
        let text = editor.string()
        let state = editor.inputTextState
        XCTAssertFalse(editor.isEmpty)
        XCTAssertEqual(state.selectionRange, draft.selectionRange)
        storage.deleteCharacters(in: NSRange(location: 0, length: storage.length))
        XCTAssertTrue(editor.isEmpty)
        XCTAssertEqual(editor.string(), "")
        XCTAssertEqual(Array(text.utf16), Array(draft.inputText.utf16))
        XCTAssertEqual(state.string, draft.inputText)
        XCTAssertEqual(state.attributes, draft.textInputState().attributes)
    }
}
