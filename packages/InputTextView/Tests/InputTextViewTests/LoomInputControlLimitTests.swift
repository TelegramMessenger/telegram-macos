import XCTest
import AppKit
import LoomAppKit; import Colors
import TGModernGrowingTextView
import LoomCore
import LoomUI
@testable import InputTextView

final class LoomInputControlLimitTests: XCTestCase {
    override func setUp() {
        super.setUp()
        UITestBootstrap.install()
    }

    private func makeControl(_ props: [Prop], changed: @escaping (Value) -> Void = { _ in }) throws -> (LoomInputControl, TGModernGrowingTextView) {
        let element = try XCTUnwrap(LoomRuntime(document: Document(nodes: [Node(kind: .textField, props: props)])).root)
        let control = LoomInputControl(element, changed: changed)
        control.update(element, theme: .light, animated: false)
        let growing = try XCTUnwrap(control.view.subviews.compactMap { $0 as? TGModernGrowingTextView }.first)
        return (control, growing)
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
            ("name", NSRange(location: 9, length: 0), "123456789", "t.me/name123456", 15, ["name123456", "name123456"], 1),
            ("name", NSRange(location: 5, length: 0), "12345678", "t.me/12345678na", 13, ["12345678na", "12345678na"], 0),
            ("name12345", NSRange(location: 14, length: 0), "😀", "t.me/name12345", 14, ["name12345", "name12345"], 1),
            ("name1234", NSRange(location: 13, length: 0), "😀", "t.me/name1234😀", 15, ["name1234😀"], 0)
        ]
        for edit in cases {
            var changes: [Value] = []
            beeps = 0
            let (control, growing) = try makeControl([Prop(.limit, .constant(10)), Prop(.prefix, .constant("t.me/")), Prop(.text, .constant(.string(edit.text)))]) { changes.append($0) }
            growing.setSelectedRange(edit.range)
            withExtendedLifetime(control) { growing.appendText(edit.insertion) }
            XCTAssertEqual(growing.string(), edit.shown)
            XCTAssertEqual(growing.selectedRange(), NSRange(location: edit.caret, length: 0), edit.shown)
            XCTAssertEqual(changes, edit.changes)
            XCTAssertEqual(beeps, edit.beeps, edit.shown)
        }
    }

    func testMarkedTextInsideThePrefixKeepsItsCaretUntilItIsCommitted() throws {
        var changes: [Value] = []
        let (control, growing) = try makeControl([Prop(.prefix, .constant("t.me/")), Prop(.text, .constant("name"))]) { changes.append($0) }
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
        let runtime = LoomRuntime(document: Document(nodes: [Node(kind: .textField, props: [Prop(.secure, .constant(true)), Prop(.prefix, .constant("t.me/"))])]))
        var changes: [Value] = []
        var submissions: [String] = []
        let control = LoomInputControl(try XCTUnwrap(runtime.root)) { changes.append($0) }
        control.onSubmit = { submissions.append($0) }
        control.update(runtime.root, theme: .light, animated: false)
        let field = try XCTUnwrap(control.responder as? NSSecureTextField)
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
        var changes: [Value] = []
        let (control, growing) = try makeControl([
            Prop(.prefix, .constant(.string(prefix))),
            Prop(.placeholder, .constant("Mock address"))
        ], changed: { changes.append($0) })

        XCTAssertEqual(growing.placeholderAttributedString?.string, "")
        control.textViewTextDidChange(equivalentPrefix + suffix)
        XCTAssertEqual(changes, [.string(suffix)])
        control.allowsTextMutation = { false }
        control.textViewTextDidChange(prefix)
        XCTAssertEqual(changes, [.string(suffix)])
        XCTAssertEqual(growing.string(), prefix + suffix)

        let insidePrefix = NSRange(location: prefix.utf16.count - 1, length: 0)
        growing.setSelectedRange(insidePrefix)
        control.textViewTextDidChangeSelectedRange(insidePrefix)
        XCTAssertEqual(growing.selectedRange(), NSRange(location: (prefix + suffix).utf16.count, length: 0))

        let afterPrefix = NSRange(location: prefix.utf16.count, length: suffix.utf16.count)
        growing.setSelectedRange(afterPrefix)
        control.textViewTextDidChangeSelectedRange(afterPrefix)
        XCTAssertEqual(growing.selectedRange(), afterPrefix)
    }
}
