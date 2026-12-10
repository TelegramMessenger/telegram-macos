import XCTest
import AppKit
@testable import TGUIKit

private final class SecureLookalikeView: NSView {
    override func accessibilitySubrole() -> NSAccessibility.Subrole? {
        return .secureTextField
    }
}

final class AgentScreenSecureInputTests: XCTestCase {
    private let secret = "CANARY-2FA-PW"

    private func makeRoot() -> NSView {
        return NSView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
    }

    private func label(_ text: String, y: CGFloat) -> NSTextField {
        let field = NSTextField(labelWithString: text)
        field.frame = NSRect(x: 10, y: y, width: 300, height: 20)
        return field
    }

    func testSecureTextFieldValueIsExcluded() {
        let root = makeRoot()
        let secure = NSSecureTextField(frame: NSRect(x: 10, y: 10, width: 300, height: 24))
        secure.stringValue = secret
        root.addSubview(secure)
        root.addSubview(label("Please create a password", y: 50))
        let texts = AgentScreen.visibleTexts(in: root)
        XCTAssertEqual(texts, ["Please create a password"])
        XCTAssertFalse(texts.joined().contains(secret))
    }

    func testPlainTextFieldIsStillCollected() {
        let root = makeRoot()
        let plain = NSTextField(frame: NSRect(x: 10, y: 10, width: 300, height: 24))
        plain.stringValue = "visible value"
        root.addSubview(plain)
        XCTAssertEqual(AgentScreen.visibleTexts(in: root), ["visible value"])
    }

    func testFieldEditorOfSecureFieldIsExcluded() {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 300), styleMask: [.titled], backing: .buffered, defer: false)
        let root = makeRoot()
        window.contentView = root
        let secure = NSSecureTextField(frame: NSRect(x: 10, y: 10, width: 300, height: 24))
        root.addSubview(secure)
        root.addSubview(label("Enter a password", y: 50))
        XCTAssertTrue(window.makeFirstResponder(secure))
        let editor = window.fieldEditor(false, for: secure) as? NSTextView
        editor?.string = secret
        secure.stringValue = secret
        XCTAssertTrue(secure.currentEditor() != nil, "the secure field is being edited")
        let texts = AgentScreen.visibleTexts(in: root)
        XCTAssertEqual(texts, ["Enter a password"])
        XCTAssertFalse(texts.joined().contains(secret))
    }

    func testDetachedFieldEditorWithSecureDelegateIsExcluded() {
        let root = makeRoot()
        let secure = NSSecureTextField(frame: NSRect(x: 10, y: 10, width: 300, height: 24))
        let editor = NSTextView(frame: NSRect(x: 10, y: 100, width: 300, height: 24))
        editor.isFieldEditor = true
        _ = editor.perform(NSSelectorFromString("setDelegate:"), with: secure)
        XCTAssertTrue(editor.delegate as? NSView === secure)
        editor.string = secret
        root.addSubview(editor)
        root.addSubview(label("Ordinary label", y: 50))
        let texts = AgentScreen.visibleTexts(in: root)
        XCTAssertEqual(texts, ["Ordinary label"])
    }

    func testPlainTextViewIsStillCollected() {
        let root = makeRoot()
        let input = NSTextView(frame: NSRect(x: 10, y: 100, width: 300, height: 24))
        input.string = "typed message"
        root.addSubview(input)
        XCTAssertEqual(AgentScreen.visibleTexts(in: root), ["typed message"])
    }

    func testViewReportingSecureSubroleIsExcluded() {
        let root = makeRoot()
        let lookalike = SecureLookalikeView(frame: NSRect(x: 10, y: 10, width: 300, height: 24))
        let inner = label(secret, y: 0)
        lookalike.addSubview(inner)
        root.addSubview(lookalike)
        root.addSubview(label("Ordinary label", y: 50))
        XCTAssertEqual(AgentScreen.visibleTexts(in: root), ["Ordinary label"])
    }

    func testContainerMarkedSecureHidesItsPlainTextViewAndFieldButCanBeUnmarked() {
        let root = makeRoot()
        let container = NSView(frame: NSRect(x: 10, y: 10, width: 300, height: 60))
        let input = NSTextView(frame: NSRect(x: 0, y: 0, width: 300, height: 24))
        input.string = secret
        let field = NSTextField(frame: NSRect(x: 0, y: 30, width: 300, height: 24))
        field.stringValue = secret
        container.addSubview(input)
        container.addSubview(field)
        root.addSubview(container)
        root.addSubview(label("Ordinary label", y: 100))
        container.setAccessibilitySubrole(.secureTextField)
        XCTAssertEqual(AgentScreen.visibleTexts(in: root), ["Ordinary label"])
        container.setAccessibilitySubrole(nil)
        XCTAssertEqual(Set(AgentScreen.visibleTexts(in: root)), [secret, "Ordinary label"])
    }
}
