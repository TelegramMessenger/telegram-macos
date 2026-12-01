import AppKit
import XCTest
import HarnessCore
@testable import AgentHarnessApp

final class FakeTextField: DictationEditableField, @unchecked Sendable {
    let lock = NSLock()
    var content: NSMutableString
    var range: CFRange
    var refuses = false
    var answers = true
    var rewrite: ((String) -> String)?

    init(_ text: String, caret: Int? = nil) {
        content = NSMutableString(string: text)
        range = CFRange(location: caret ?? (text as NSString).length, length: 0)
    }

    var string: String {
        lock.withLock { content as String }
    }

    func selection() -> CFRange? {
        lock.withLock { answers ? range : nil }
    }

    func text(_ query: CFRange) -> String? {
        lock.withLock {
            guard query.location >= 0, query.location + query.length <= content.length else { return nil }
            return content.substring(with: NSRange(location: query.location, length: query.length))
        }
    }

    func select(_ query: CFRange) -> Bool {
        lock.withLock {
            guard query.location >= 0, query.location + query.length <= content.length else { return false }
            range = query
            return true
        }
    }

    func insert(_ text: String) -> Bool {
        lock.withLock {
            guard !refuses else { return false }
            let text = rewrite?(text) ?? text
            content.replaceCharacters(in: NSRange(location: range.location, length: range.length), with: text)
            range = CFRange(location: range.location + (text as NSString).length, length: 0)
            return true
        }
    }

    func userTypes(_ text: String) {
        _ = insert(text)
    }
}

final class DictationFieldEditorTests: XCTestCase {
    private func play(_ texts: [String], on field: FakeTextField, editor: DictationFieldEditor, previous: String? = nil) -> DictationLiveEdit {
        var plan = DictationLiveEdit(previous: previous)
        for text in texts {
            let before = plan.region
            var region = before
            for step in plan.plan(text) {
                let prior = region
                region = DictationLiveEdit.applying(step, to: region)
                editor.apply(step, before: prior, after: region)
            }
        }
        return plan
    }

    func testTheFieldFollowsEveryHypothesisAndEndsWithTheCursorAfterTheWords() {
        let field = FakeTextField("Note: ")
        let editor = DictationFieldEditor(field: field)
        let plan = play(["Hello", "Hello word", "Hello world", "Hello world.", "So, hello world."], on: field, editor: editor)
        XCTAssertFalse(editor.halted)
        XCTAssertEqual(field.string, "Note: So, hello world.")
        XCTAssertEqual(plan.region, "So, hello world.")
        XCTAssertEqual(editor.confirmed, "So, hello world.")
        XCTAssertEqual(field.range.location, ("Note: So, hello world." as NSString).length)
        XCTAssertEqual(field.range.length, 0)
    }

    func testTheWordsGoWhereTheCursorWasAndTextAfterItStays() {
        let field = FakeTextField("Dear Ann,  Bye", caret: 10)
        let editor = DictationFieldEditor(field: field)
        _ = play(["thanks", "thanks a lot", "Thanks a lot!"], on: field, editor: editor)
        XCTAssertEqual(field.string, "Dear Ann, Thanks a lot! Bye")
        XCTAssertEqual(field.range.location, 23)
    }

    func testTheFirstWordsReplaceASelectionLikeTyping() {
        let field = FakeTextField("Hi old text")
        field.range = CFRange(location: 3, length: 8)
        let editor = DictationFieldEditor(field: field)
        _ = play(["new words"], on: field, editor: editor)
        XCTAssertEqual(field.string, "Hi new words")
        XCTAssertFalse(editor.halted)
    }

    func testTakingTheWordsBackLeavesTheFieldAsItWas() {
        let field = FakeTextField("Note: ")
        let editor = DictationFieldEditor(field: field)
        _ = play(["Hello there", ""], on: field, editor: editor)
        XCTAssertEqual(field.string, "Note: ")
        XCTAssertEqual(field.range.location, 6)
        XCTAssertFalse(editor.halted)
    }

    func testAMovedCursorStopsTheEditingAndNothingIsTouched() {
        let field = FakeTextField("")
        let editor = DictationFieldEditor(field: field)
        var plan = play(["Hello world"], on: field, editor: editor)
        _ = field.select(CFRange(location: 0, length: 0))
        let before = plan.region
        for step in plan.plan("Hello world, friend") {
            editor.apply(step, before: before, after: plan.region)
        }
        XCTAssertTrue(editor.halted)
        XCTAssertEqual(editor.reason, "the cursor moved")
        XCTAssertEqual(field.string, "Hello world")
        XCTAssertEqual(editor.confirmed, "Hello world")
    }

    func testTextTheUserChangedInsideTheWordsIsNeverOverwritten() {
        let field = FakeTextField("")
        let editor = DictationFieldEditor(field: field)
        var plan = play(["Hello world"], on: field, editor: editor)
        _ = field.select(CFRange(location: 5, length: 0))
        field.userTypes(",")
        _ = field.select(CFRange(location: 11, length: 0))
        let before = plan.region
        for step in plan.plan("Hello world.") {
            editor.apply(step, before: before, after: plan.region)
        }
        XCTAssertTrue(editor.halted)
        XCTAssertEqual(editor.reason, "the text was changed")
        XCTAssertEqual(field.string, "Hello, world")
        let after = editor.confirmed
        editor.apply(.append(" more"), before: "Hello world.", after: "Hello world. more")
        XCTAssertEqual(field.string, "Hello, world")
        XCTAssertEqual(editor.confirmed, after)
    }

    func testAFieldThatRefusesTextOrStopsAnsweringStopsTheEditing() {
        let refusing = FakeTextField("")
        refusing.refuses = true
        let editor = DictationFieldEditor(field: refusing)
        editor.apply(.append("Hi"), before: "", after: "Hi")
        XCTAssertTrue(editor.halted)
        XCTAssertEqual(editor.reason, "the field refused the text")
        XCTAssertEqual(editor.confirmed, "")
        let silent = FakeTextField("")
        silent.answers = false
        let other = DictationFieldEditor(field: silent)
        other.apply(.append("Hi"), before: "", after: "Hi")
        XCTAssertEqual(other.reason, "the field stopped answering")
    }

    func testWordsAFieldRewroteCountAsTypedSoTheyAreNeverTypedAgain() {
        let field = FakeTextField("")
        field.rewrite = { $0.replacingOccurrences(of: "'", with: "\u{2019}") }
        let editor = DictationFieldEditor(field: field)
        _ = play(["Let's", "Let's go"], on: field, editor: editor)
        XCTAssertTrue(editor.halted)
        XCTAssertTrue(editor.reason?.hasPrefix(DictationFieldEditor.afterward) == true)
        XCTAssertEqual(editor.confirmed, "Let's")
        XCTAssertEqual(field.string, "Let\u{2019}s")
        var typing = DictationLiveTyping(previous: nil, consumed: editor.confirmed, typed: editor.confirmed)
        XCTAssertEqual(typing.remainder(final: "Let's go"), " go")
    }

    func testEditsInTheMiddleOfLongTextKeepUTF16Offsets() {
        let field = FakeTextField("👋 ")
        let editor = DictationFieldEditor(field: field)
        _ = play(["Привет мир", "Привет, мир!", "Привет, мир! 👍"], on: field, editor: editor, previous: "👋 ")
        XCTAssertFalse(editor.halted)
        XCTAssertEqual(field.string, "👋 Привет, мир! 👍")
        XCTAssertEqual(field.range.location, ("👋 Привет, мир! 👍" as NSString).length)
    }

    func testATextViewOfOurOwnIsNeverEditedInPlace() throws {
        NSApplication.shared.setActivationPolicy(.accessory)
        NSApp.finishLaunching()
        let window = NSWindow(contentRect: NSRect(x: -20000, y: -20000, width: 300, height: 100), styleMask: [.borderless], backing: .buffered, defer: true)
        window.contentView = NSTextView(frame: NSRect(x: 0, y: 0, width: 300, height: 100))
        window.orderFrontRegardless()
        defer { window.orderOut(nil) }
        guard let element = textArea(in: AXUIElementCreateApplication(getpid()), depth: 6), DictationField.settable(element, kAXSelectedTextAttribute) else {
            throw XCTSkip("Accessibility can't reach this process's own text view")
        }
        XCTAssertNil(DictationField.editable(element))
    }

    private func textArea(in element: AXUIElement, depth: Int) -> AXUIElement? {
        if DictationPaster.attribute(element, kAXRoleAttribute) == kAXTextAreaRole as String {
            return element
        }
        var children: CFTypeRef?
        guard depth > 0, AXUIElementCopyAttributeValue(element, kAXChildrenAttribute as CFString, &children) == .success, let children = children as? [AXUIElement] else {
            return nil
        }
        return children.lazy.compactMap { self.textArea(in: $0, depth: depth - 1) }.first
    }
}
