import XCTest
import AppKit
import TGUIKit
import TGModernGrowingTextView
import LoomCore
import LoomUI
@testable import InputTextView

final class LoomInputControlLimitTests: XCTestCase {
    override func setUp() {
        super.setUp()
        UITestBootstrap.install()
    }

    private func makeControl(_ props: [Prop]) throws -> (LoomInputControl, TGModernGrowingTextView) {
        let element = try XCTUnwrap(LoomRuntime(document: Document(nodes: [Node(kind: .textField, props: props)])).root)
        let control = LoomInputControl(element, changed: { _ in })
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
}
