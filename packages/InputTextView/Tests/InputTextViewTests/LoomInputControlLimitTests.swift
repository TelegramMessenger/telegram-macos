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

    func testLoomFieldWithoutALimitAcceptsTextPastTheCounterThreshold() throws {
        let (control, growing) = try makeControl([])
        XCTAssertEqual(control.maxCharactersLimit(growing), 10000)
        XCTAssertTrue(control.textViewAllowsReplacementText(String(repeating: "a", count: 300)))
    }

    func testLoomFieldWithAHardLimitHandsItToTheTextViewForTypingPasteAndIME() throws {
        let (control, growing) = try makeControl([Prop(.limit, .constant(.int(255)))])
        XCTAssertEqual(control.maxCharactersLimit(growing), 255)
    }

    func testLoomFieldHardLimitCountsThePrefix() throws {
        let (control, growing) = try makeControl([Prop(.limit, .constant(.int(32))), Prop(.prefix, .constant("t.me/"))])
        XCTAssertEqual(control.maxCharactersLimit(growing), 32 + Int32("t.me/".utf16.count))
    }

    func testPrefixProtectsNativeSelectionAndEmitsOnlyTheEditableGraphemes() throws {
        let prefix = "👩🏽‍💻e\u{301}/"
        let equivalentPrefix = "👩🏽‍💻é/"
        let suffix = "🇺🇳e\u{301}"
        var changes: [Value] = []
        let (control, growing) = try makeControl([
            Prop(.limit, .constant(.int(32))),
            Prop(.prefix, .constant(.string(prefix))),
            Prop(.placeholder, .constant("Mock address"))
        ], changed: { changes.append($0) })

        XCTAssertEqual(control.maxCharactersLimit(growing), 32 + Int32(prefix.utf16.count))
        XCTAssertEqual(growing.placeholderAttributedString?.string, "")
        control.textViewTextDidChange(equivalentPrefix + suffix)
        XCTAssertEqual(changes, [.string(suffix)])
        control.textViewTextDidChange("invalid-prefix")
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
