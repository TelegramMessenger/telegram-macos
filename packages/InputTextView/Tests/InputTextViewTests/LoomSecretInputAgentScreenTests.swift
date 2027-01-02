import XCTest
import AppKit
@testable import InputTextView
import LoomCompiler
import LoomCore
import LoomUI
import LoomAppKit; import FoundationUtils; import Colors

final class LoomSecretInputAgentScreenTests: XCTestCase {
    private let secret = "CANARY-PROXY-SECRET"

    private func makeControl(secretField: String) throws -> (LoomInputControl, Element) {
        UITestBootstrap.install()
        let source = "TextField(\"Secret\")" + (secretField.isEmpty ? "" : ".secretField(\"\(secretField)\")")
        let element = try XCTUnwrap(LoomRustSession(document: LoomCompiler.compile(source)).root)
        let control = LoomInputControl(element.slot, changed: { _ in })
        control.update(element.slot, theme: .light, animated: false)
        return (control, element)
    }

    private func visibleTexts(of control: LoomInputControl) throws -> [String] {
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 400, height: 200))
        control.view.frame = NSRect(x: 10, y: 10, width: 300, height: 40)
        root.addSubview(control.view)
        let growing = try XCTUnwrap(control.native as? LoomPlainInputField)
        growing.editor.surface.frame = control.view.bounds
        control.setSecretText(secret)
        growing.write(secret, movesCaretToEnd: false)
        return LoomScreenReport.visibleTexts(in: root)
    }

    func testTextTypedIntoASecretLoomFieldIsNotVisibleToTheAgent() throws {
        let (control, _) = try makeControl(secretField: "proxy.secret")
        let texts = try visibleTexts(of: control)
        XCTAssertFalse(texts.joined().contains(secret), "\(texts)")
    }

    func testSwitchingTheNativeSecretEditorKeepsItsFocusAndValue() throws {
        let (control, _) = try makeControl(secretField: "proxy.secret")
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 320, height: 120), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let frame = NSRect(x: 10, y: 10, width: 290, height: 34)
        control.view.frame = control.frame(for: frame)
        window.contentView?.addSubview(control.view)
        let original = try XCTUnwrap(control.responder as? any LoomPageView)
        control.setSecretText(secret)
        XCTAssertTrue(window.makeFirstResponder(original))
        control.native?.selection = NSRange(location: 2, length: 3)

        let source = "TextField().secretField(\"proxy.secret\")"
        let runtime = try LoomRustSession(document: LoomCompiler.compile(source + ".secure(true)"))
        control.update(runtime.root.slot, theme: .light, animated: false)
        control.view.frame = control.frame(for: frame)
        let masked = try XCTUnwrap(control.responder as? NSSecureTextField)
        XCTAssertTrue(window.firstResponder === masked.currentEditor() || window.firstResponder === masked)
        XCTAssertEqual(control.secretText, secret)

        let revealed = try LoomRustSession(document: LoomCompiler.compile(source))
        control.update(revealed.root.slot, theme: .light, animated: false)
        control.view.frame = control.frame(for: frame)
        let editor = try XCTUnwrap(control.responder as? any LoomPageView)
        XCTAssertIdentical(window.firstResponder, editor)
        XCTAssertEqual(control.native?.text, secret)
        XCTAssertEqual(control.native?.selection, NSRange(location: 2, length: 3))
        XCTAssertFalse(LoomScreenReport.visibleTexts(in: try XCTUnwrap(window.contentView)).contains(secret))
    }

    func testASecretRichFieldHidesItsSurfaceFromTheAgent() throws {
        UITestBootstrap.install()
        let document = try LoomCompiler.compile("TextField(\"Secret\").rich([\"plainGrowing\": true]).secretField(\"auth.word\")")
        let element = try XCTUnwrap(LoomRustSession(document: document).root)
        let control = LoomRichInputControl(element.slot, changed: { _ in })
        control.update(element.slot, theme: .light, animated: false)
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 400, height: 200))
        control.view.frame = control.frame(for: NSRect(x: 10, y: 10, width: 300, height: 40))
        root.addSubview(control.view)
        control.setSecretText(secret)
        let editor = try XCTUnwrap(control.responder as? any LoomPageView)
        XCTAssertEqual(editor.documentTextInput?.accessibility.value, secret)
        XCTAssertTrue(editor.isDescendant(of: control.view))
        XCTAssertEqual(control.view.accessibilitySubrole(), .secureTextField)
        let texts = LoomScreenReport.visibleTexts(in: root)
        XCTAssertFalse(texts.joined().contains(secret), "\(texts)")
    }

    func testOnlyASecretLoomFieldReportsASecureSubrole() throws {
        let (secretControl, secretElement) = try makeControl(secretField: "proxy.secret"), size = CGSize(width: 180, height: 34)
        XCTAssertEqual(secretControl.view.accessibilitySubrole(), .secureTextField)
        XCTAssertNil(LoomInputControl.preview(secretElement.slot, size: size, scale: 2, theme: .light), "A picture can't show what the field keeps")
        let (ordinaryControl, ordinaryElement) = try makeControl(secretField: "")
        XCTAssertNotEqual(ordinaryControl.view.accessibilitySubrole(), .secureTextField)
        XCTAssertNotNil(LoomInputControl.preview(ordinaryElement.slot, size: size, scale: 2, theme: .light))
    }
}
