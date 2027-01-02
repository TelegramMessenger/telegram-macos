import XCTest
import AppKit
import LoomAppKit; import Colors
import LoomCompiler
import LoomCore
import LoomUI
@testable import InputTextView

final class LoomInputControlLimitTests: XCTestCase {
    private var changes: [Value] = []
    private func makeControl(_ field: String, text: String = "", prefix: String = "", permission: (() -> Bool)? = nil) throws -> (LoomInputControl, LoomPlainInputField) {
        UITestBootstrap.install()
        changes.removeAll()
        let document = try LoomCompiler.compile("state text = \"\"\nstate prefix = \"\"\n" + field)
        let element = try XCTUnwrap(LoomRustSession(document: document, initialState: ["text": .string(text), "prefix": .string(prefix)]).root)
        let control = LoomInputControl(element.slot) { [weak self] in self?.changes.append($0) }
        control.allowsTextMutation = permission
        control.update(element.slot, theme: .light, animated: false)
        return (control, try XCTUnwrap(control.native as? LoomPlainInputField))
    }

    func testTheNativeLimitCountsThePrefixInUTF16() throws {
        for (limit, prefix, expected) in [(0, "", 10000), (255, "", 255), (32, "t.me/", 37), (32, "👩🏽‍💻e\u{301}/", 42)] {
            let (control, _) = try makeControl("TextField().prefix(prefix).limit(\(limit))", prefix: prefix)
            XCTAssertEqual(control.fieldCharacterLimit, Int32(expected))
            XCTAssertTrue(control.allowsFieldReplacement(String(repeating: "a", count: 300)))
        }
    }

    func testNativeRangeEditsKeepThePrefixCaretAndLimitFeedback() throws {
        var beeps = 0
        let beep = LoomModalMorph.beep
        LoomModalMorph.beep = { beeps += 1 }
        defer { LoomModalMorph.beep = beep }
        let cases: [(text: String, range: NSRange?, insertion: String, shown: String, caret: Int, changes: [Value], beeps: Int)] = [
            ("name", NSRange(location: 4, length: 1), "", "t.me/name", 9, [], 0),
            ("name", NSRange(location: 5, length: 4), "new", "t.me/new", 8, ["new"], 0),
            ("a👨‍👩‍👧b", NSRange(location: 6, length: 8), "🇺🇳", "t.me/a🇺🇳b", 10, ["a🇺🇳b"], 0),
            ("", NSRange(location: 5, length: 0), "123456789😀", "t.me/123456789", 14, ["123456789", "123456789"], 1),
            ("", NSRange(location: 5, length: 0), "12345678🇺🇳", "t.me/12345678", 13, ["12345678", "12345678"], 1),
            ("", NSRange(location: 5, length: 0), "👨‍👩‍👧‍👦", "t.me/", 5, ["", ""], 1),
            ("", NSRange(location: 5, length: 0), "123456789e\u{301}", "t.me/123456789", 14, ["123456789", "123456789"], 1),
            ("", NSRange(location: 5, length: 0), "123456🇺🇳", "t.me/123456🇺🇳", 15, ["123456🇺🇳"], 0),
            ("name", nil, "123456789", "t.me/name123456", 15, ["name123456", "name123456"], 1),
            ("name", NSRange(location: 5, length: 0), "12345678", "t.me/12345678na", 13, ["12345678na", "12345678na"], 0)
        ]
        for edit in cases {
            beeps = 0
            let (control, growing) = try makeControl("TextField(text: $text).prefix(prefix).limit(10)", text: edit.text, prefix: "t.me/")
            growing.selection = edit.range ?? growing.selection
            withExtendedLifetime(control) { growing.editor.insertText(edit.insertion, replacementRange: growing.selection) }
            XCTAssertEqual(growing.text, edit.shown)
            XCTAssertEqual(growing.selection, NSRange(location: edit.caret, length: 0), edit.shown)
            XCTAssertEqual(changes, edit.changes)
            XCTAssertEqual(beeps, edit.beeps, edit.shown)
        }
    }

    func testTheLimitKeepsCompleteCharactersInTheFieldFont() throws {
        let (control, growing) = try makeControl("TextField().limit(3)")
        withExtendedLifetime(control) { growing.editor.insertText("a👍🏽", replacementRange: growing.selection) }
        XCTAssertEqual(growing.text, "a")
        XCTAssertEqual(growing.selection, NSRange(location: 1, length: 0))
        XCTAssertNotNil(growing.editor.attributedString().attribute(.font, at: 0, effectiveRange: nil))
    }

    func testMarkedTextInsideThePrefixKeepsItsCaretUntilItIsCommitted() throws {
        let (control, growing) = try makeControl("TextField(text: $text).prefix(prefix)", text: "name", prefix: "t.me/")
        growing.editor.setMarkedText("か", selectedRange: NSRange(location: 1, length: 0), replacementRange: NSRange(location: 2, length: 0))
        control.fieldSelectionChanged(growing.selection)
        XCTAssertEqual(growing.text, "t.かme/name")
        XCTAssertEqual(growing.selection, NSRange(location: 3, length: 0))
        growing.editor.insertText("か", replacementRange: NSRange(location: NSNotFound, length: 0))
        XCTAssertEqual(growing.text, "t.me/name")
        XCTAssertEqual(growing.selection, NSRange(location: 9, length: 0))
        XCTAssertEqual(changes, [])
    }

    func testSecureFieldKeepsCaretCommandsNativeAndIgnoresThePrefix() throws {
        UITestBootstrap.install()
        changes.removeAll()
        let element = try XCTUnwrap(LoomRustSession(document: LoomCompiler.compile("TextField().secure(true).prefix(\"t.me/\")")).root)
        let control = LoomInputControl(element.slot) { [weak self] in self?.changes.append($0) }
        control.view.frame = control.frame(for: CGRect(x: 0, y: 0, width: 300, height: 40))
        control.update(element.slot, theme: .light, animated: false)
        let field = try XCTUnwrap(control.view.subviews.compactMap { $0 as? NSSecureTextField }.first)
        var submissions: [String] = []
        control.onSubmit = { submissions.append($0) }
        XCTAssertIdentical(control.responder, field)
        let delegate = try XCTUnwrap(field.delegate)
        field.stringValue = "👨‍👩‍👧CANARY"
        delegate.controlTextDidChange?(Notification(name: NSControl.textDidChangeNotification, object: field))
        XCTAssertTrue(changes == [.string("👨‍👩‍👧CANARY")])
        XCTAssertEqual(delegate.control?(field, textView: NSTextView(), doCommandBy: #selector(NSResponder.moveLeft(_:))), false)
        XCTAssertEqual(delegate.control?(field, textView: NSTextView(), doCommandBy: #selector(NSResponder.insertNewline(_:))), true)
        XCTAssertTrue(submissions == ["👨‍👩‍👧CANARY"])
    }

    func testPrefixProtectsNativeSelectionAndEmitsOnlyTheEditableGraphemes() throws {
        let prefix = "👩🏽‍💻e\u{301}/"
        let equivalentPrefix = "👩🏽‍💻é/"
        let suffix = "🇺🇳e\u{301}"
        let (control, growing) = try makeControl("TextField(\"Mock address\").prefix(prefix)", prefix: prefix)
        XCTAssertNil(control.placeholderLabel)
        control.fieldTextChanged(equivalentPrefix + suffix)
        XCTAssertEqual(changes, [.string(suffix)])
        control.allowsTextMutation = { false }
        control.fieldTextChanged(prefix)
        XCTAssertEqual(changes, [.string(suffix)])
        XCTAssertEqual(growing.text, prefix + suffix)

        let inside = NSRange(location: prefix.utf16.count - 1, length: 0)
        let after = NSRange(location: prefix.utf16.count, length: suffix.utf16.count)
        for (selection, expected) in [(inside, NSRange(location: after.upperBound, length: 0)), (after, after)] {
            growing.selection = selection
            control.fieldSelectionChanged(selection)
            XCTAssertEqual(growing.selection, expected)
        }
    }

    func testSessionPermissionCannotUnlockADisabledProfileField() throws {
        let (control, field) = try makeControl("TextField().disabled(true)", permission: { true })
        XCTAssertFalse(field.isEditable)
        XCTAssertFalse(control.allowsFieldEditing)
        control.fieldTextChanged("blocked")
        XCTAssertTrue(changes.isEmpty)
    }

    func testOnlyADisabledSecretFieldRefusesText() throws {
        for (secret, disabled, accepted) in [("test.secret", false, true), ("test.secret", true, false), ("", true, true)] {
            let (control, field) = try makeControl("TextField().secretField(\"\(secret)\").disabled(\(disabled))")
            XCTAssertEqual(control.allowsFieldEditing, accepted, "\(secret) \(disabled)")
            XCTAssertEqual(field.isEditable, accepted, "\(secret) \(disabled)")
            control.fieldTextChanged("canary")
            XCTAssertEqual(changes, accepted ? ["canary"] : [], "\(secret) \(disabled)")
        }
    }
}
