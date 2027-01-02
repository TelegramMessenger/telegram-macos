import XCTest
import AppKit
import LoomAppKit; import FoundationUtils; import Colors
import LoomCompiler
import LoomCore
import LoomUI
@testable import InputTextView

final class LoomInputControlLinesTests: InputEditorTestCase {
    private func element(_ text: String, lines: Int?) throws -> Element {
        let source = "state text = \"\"\nTextField(text: $text)" + (lines.map { ".lineLimit(\($0))" } ?? "")
        return try XCTUnwrap(LoomRustSession(document: LoomCompiler.compile(source), initialState: ["text": .string(text)]).root)
    }

    func testALineLimitGivesTheTextViewAScrollableMaximumHeight() throws {
        let limited = try element("a\nb\nc\nd\ne\nf", lines: 4)
        let control = LoomInputControl(limited.slot, changed: { _ in })
        control.update(limited.slot, theme: .light, animated: false)
        let growing = try XCTUnwrap(control.native as? LoomPlainInputField)
        let cap = try XCTUnwrap(LoomInputControl.lineCap(limited.slot, font: .normal(.text)))
        XCTAssertEqual(growing.maximumHeight, max(34, cap + 2))
        XCTAssertFalse(growing.surface === growing.editor.surface)
        let plain = try element("a", lines: nil)
        let other = LoomInputControl(plain.slot, changed: { _ in })
        other.update(plain.slot, theme: .light, animated: false)
        let unlimited = try XCTUnwrap(other.native as? LoomPlainInputField)
        XCTAssertEqual(unlimited.maximumHeight, 10000)
        XCTAssertTrue(unlimited.surface === unlimited.editor.surface)
    }
}
