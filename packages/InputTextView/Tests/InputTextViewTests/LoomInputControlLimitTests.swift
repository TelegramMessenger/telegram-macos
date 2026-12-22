import XCTest
import AppKit
import LoomAppKit; import Colors
import TGModernGrowingTextView
import LoomCore
import LoomUI
@testable import InputTextView

final class LoomInputControlLimitTests: XCTestCase {
    private var changes: [Value] = []

    private func makeControl<Field: NSView>(_ props: [Prop], as _: Field.Type = TGModernGrowingTextView.self) throws -> (LoomInputControl, Field) {
        UITestBootstrap.install()
        changes.removeAll()
        let element = try XCTUnwrap(LoomRuntime(document: Document(nodes: [Node(kind: .textField, props: props)])).root)
        let control = LoomInputControl(element) { [weak self] in self?.changes.append($0) }
        control.update(element, theme: .light, animated: false)
        return (control, try XCTUnwrap(control.view.subviews.compactMap { $0 as? Field }.first))
    }

    func testTheNativeLimitCountsThePrefixInUTF16() throws {
        for (limit, prefix, expected) in [(0, "", 10000), (255, "", 255), (32, "t.me/", 37), (32, "👩🏽‍💻e\u{301}/", 42)] {
            let (control, growing) = try makeControl([Prop(.limit, .constant(.int(limit))), Prop(.prefix, .constant(.string(prefix)))])
            XCTAssertEqual(control.maxCharactersLimit(growing), Int32(expected))
            XCTAssertTrue(control.textViewAllowsReplacementText(String(repeating: "a", count: 300)))
        }
    }

    func testNativeRangeEditsKeepThePrefixCaretAndLimitFeedback() throws {
        var beeps = 0
        let beep = LoomModalMorph.beep
        LoomModalMorph.beep = { beeps += 1 }
        defer { LoomModalMorph.beep = beep }
        let cases: [(text: String, range: NSRange, insertion: String, shown: String, caret: Int, changes: [Value], beeps: Int)] = [
            ("name", NSRange(location: 4, length: 1), "", "t.me/name", 9, [], 0),
            ("name", NSRange(location: 5, length: 4), "new", "t.me/new", 8, ["new"], 0),
            ("a👨‍👩‍👧b", NSRange(location: 6, length: 8), "🇺🇳", "t.me/a🇺🇳b", 10, ["a🇺🇳b"], 0),
            ("", NSRange(location: 5, length: 0), "123456789😀", "t.me/123456789", 14, ["123456789", "123456789"], 1),
            ("", NSRange(location: 5, length: 0), "12345678🇺🇳", "t.me/12345678", 13, ["12345678", "12345678"], 1),
            ("", NSRange(location: 5, length: 0), "12345678👨‍👩‍👧", "t.me/12345678", 13, ["12345678", "12345678"], 1),
            ("", NSRange(location: 5, length: 0), "123456789e\u{301}", "t.me/123456789", 14, ["123456789", "123456789"], 1),
            ("", NSRange(location: 5, length: 0), "123456🇺🇳", "t.me/123456🇺🇳", 15, ["123456🇺🇳"], 0),
            ("name", NSRange(location: 9, length: 0), "123456789", "t.me/name123456", 15, ["name123456", "name123456"], 1),
            ("name", NSRange(location: 5, length: 0), "12345678", "t.me/12345678na", 13, ["12345678na", "12345678na"], 0)
        ]
        for edit in cases {
            beeps = 0
            let (control, growing) = try makeControl([Prop(.limit, .constant(10)), Prop(.prefix, .constant("t.me/")), Prop(.text, .constant(.string(edit.text)))])
            growing.setSelectedRange(edit.range)
            withExtendedLifetime(control) { growing.appendText(edit.insertion) }
            XCTAssertEqual(growing.string(), edit.shown)
            XCTAssertEqual(growing.selectedRange(), NSRange(location: edit.caret, length: 0), edit.shown)
            XCTAssertEqual(changes, edit.changes)
            XCTAssertEqual(beeps, edit.beeps, edit.shown)
        }
    }

    func testAttributedTextLimitKeepsCompleteCharactersAndAttributes() throws {
        let (control, growing) = try makeControl([Prop(.limit, .constant(3))])
        let text = NSAttributedString(string: "a👍🏽", attributes: [.font: NSFont.systemFont(ofSize: 13), .underlineStyle: 1])
        withExtendedLifetime(control) { growing.setAttributedString(text, animated: false) }
        XCTAssertEqual(growing.string(), "a")
        XCTAssertEqual(growing.selectedRange(), NSRange(location: 1, length: 0))
        XCTAssertEqual(growing.attributedString().attribute(.underlineStyle, at: 0, effectiveRange: nil) as? Int, 1)
    }

    func testMarkedTextInsideThePrefixKeepsItsCaretUntilItIsCommitted() throws {
        let (control, growing) = try makeControl([Prop(.prefix, .constant("t.me/")), Prop(.text, .constant("name"))])
        growing.inputView.setMarkedText("か", selectedRange: NSRange(location: 1, length: 0), replacementRange: NSRange(location: 2, length: 0))
        control.textViewTextDidChangeSelectedRange(growing.selectedRange())
        XCTAssertEqual(growing.string(), "t.かme/name")
        XCTAssertEqual(growing.selectedRange(), NSRange(location: 3, length: 0))
        growing.insertText("か", replacementRange: NSRange(location: NSNotFound, length: 0))
        XCTAssertEqual(growing.string(), "t.me/name")
        XCTAssertEqual(growing.selectedRange(), NSRange(location: 9, length: 0))
        XCTAssertEqual(changes, [])
    }

    func testSecureFieldKeepsCaretCommandsNativeAndIgnoresThePrefix() throws {
        let (control, field) = try makeControl([Prop(.secure, .constant(true)), Prop(.prefix, .constant("t.me/"))], as: NSSecureTextField.self)
        var submissions: [String] = []
        control.onSubmit = { submissions.append($0) }
        XCTAssertIdentical(control.responder, field)
        field.stringValue = "👨‍👩‍👧CANARY"
        control.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: field))
        XCTAssertTrue(changes == [.string("👨‍👩‍👧CANARY")])
        XCTAssertFalse(control.control(field, textView: NSTextView(), doCommandBy: #selector(NSResponder.moveLeft(_:))))
        XCTAssertTrue(control.control(field, textView: NSTextView(), doCommandBy: #selector(NSResponder.insertNewline(_:))))
        XCTAssertTrue(submissions == ["👨‍👩‍👧CANARY"])
    }

    func testPrefixProtectsNativeSelectionAndEmitsOnlyTheEditableGraphemes() throws {
        let prefix = "👩🏽‍💻e\u{301}/"
        let equivalentPrefix = "👩🏽‍💻é/"
        let suffix = "🇺🇳e\u{301}"
        let (control, growing) = try makeControl([Prop(.prefix, .constant(.string(prefix))), Prop(.placeholder, .constant("Mock address"))])
        XCTAssertEqual(growing.placeholderAttributedString?.string, "")
        control.textViewTextDidChange(equivalentPrefix + suffix)
        XCTAssertEqual(changes, [.string(suffix)])
        control.allowsTextMutation = { false }
        control.textViewTextDidChange(prefix)
        XCTAssertEqual(changes, [.string(suffix)])
        XCTAssertEqual(growing.string(), prefix + suffix)

        let inside = NSRange(location: prefix.utf16.count - 1, length: 0)
        let after = NSRange(location: prefix.utf16.count, length: suffix.utf16.count)
        for (selection, expected) in [(inside, NSRange(location: after.upperBound, length: 0)), (after, after)] {
            growing.setSelectedRange(selection)
            control.textViewTextDidChangeSelectedRange(selection)
            XCTAssertEqual(growing.selectedRange(), expected)
        }
    }
}
