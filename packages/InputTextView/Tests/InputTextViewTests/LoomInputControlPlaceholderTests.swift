import XCTest
import AppKit
@testable import InputTextView
import InputView
import LoomCompiler
import LoomCore
import LoomUI
import TelegramTheme
import LoomAppKit; import Colors

final class LoomInputControlPlaceholderTests: XCTestCase {
    func testEditingColorOverridesRefreshAndClear() throws {
        UITestBootstrap.install()
        let element = try XCTUnwrap(LoomRustSession(document: LoomCompiler.compile("TextField()")).root)
        let control = LoomInputControl(element.slot, changed: { _ in })
        var fieldTheme = LoomTheme.light
        control.update(element.slot, theme: fieldTheme, animated: false)
        let growing = try XCTUnwrap(control.native as? LoomPlainInputField)
        XCTAssertEqual(growing.editor.caretColor, theme.colors.indicatorColor)

        fieldTheme.colors["fieldCaret"] = PlatformColor.white.cgColor
        control.update(element.slot, theme: fieldTheme, animated: false)
        XCTAssertEqual(growing.editor.caretColor.cgColor, PlatformColor.white.cgColor)

        control.update(element.slot, theme: .light, animated: false)
        XCTAssertEqual(growing.editor.caretColor, theme.colors.indicatorColor)
    }

    func testSecureFieldConfiguresItsCaretBeforeTypingAndWhenFocusReturns() throws {
        UITestBootstrap.install()
        let runtime = try LoomRustSession(document: LoomCompiler.compile("TextField().secure(true).secretField(\"test.secure\")"))
        let fieldControl = LoomInputControl(runtime.root.slot, changed: { _ in })
        let frame = NSRect(x: 0, y: 0, width: 320, height: 130)
        let window = NSWindow(contentRect: frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        fieldControl.view.frame = NSRect(x: 20, y: 70, width: 260, height: 36)
        window.contentView?.addSubview(fieldControl.view)
        let other = NSTextField(frame: NSRect(x: 20, y: 20, width: 260, height: 34))
        window.contentView?.addSubview(other)
        var fieldTheme = LoomTheme.light
        fieldTheme.colors["fieldCaret"] = PlatformColor(.systemRed).cgColor
        fieldControl.update(runtime.root.slot, theme: fieldTheme, animated: false)
        let secure = try XCTUnwrap(fieldControl.responder as? NSSecureTextField)
        XCTAssertTrue(type(of: secure) == NSSecureTextField.self)
        secure.selectText(nil)
        let editor = try XCTUnwrap(secure.currentEditor() as? NSTextView)
        XCTAssertTrue(editor.isFieldEditor)
        XCTAssertIdentical(window.firstResponder, editor)
        XCTAssertEqual(editor.insertionPointColor.cgColor, PlatformColor(.systemRed).cgColor)
        XCTAssertTrue(editor.string.isEmpty)

        fieldTheme.colors["fieldCaret"] = PlatformColor(.systemGreen).cgColor
        fieldControl.update(runtime.root.slot, theme: fieldTheme, animated: false)
        XCTAssertIdentical(secure.currentEditor(), editor)
        XCTAssertEqual(editor.insertionPointColor.cgColor, PlatformColor(.systemGreen).cgColor)

        other.selectText(nil)
        XCTAssertNotIdentical(window.firstResponder, editor)
        secure.selectText(nil)
        let resumed = try XCTUnwrap(secure.currentEditor() as? NSTextView)
        XCTAssertIdentical(window.firstResponder, resumed)
        XCTAssertTrue(resumed.isFieldEditor)
        XCTAssertEqual(resumed.insertionPointColor.cgColor, PlatformColor(.systemGreen).cgColor)
        XCTAssertTrue(resumed.string.isEmpty)
    }

    func testPlaceholderColorOptInPreservesTintDefaults() throws {
        UITestBootstrap.install()
        let loomTheme = LoomTheme.light
        let size = CGSize(width: 180, height: 34)
        func element(tint: Value) throws -> Element {
            try LoomRustSession(document: LoomCompiler.compile("state tint = nil\nTextField(\"Placeholder\").tint(tint)"), initialState: ["tint": tint]).root
        }

        let untinted = try element(tint: .null)
        let control = LoomInputControl(untinted.slot, changed: { _ in })
        control.view.frame.size = size

        func placeholderColor() throws -> PlatformColor? {
            let attributed = try XCTUnwrap(control.placeholderLabel?.bridged)
            XCTAssertEqual(attributed.string, "Placeholder")
            return (attributed.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor).map { PlatformColor($0) }
        }

        control.update(untinted.slot, theme: loomTheme, animated: false)
        XCTAssertEqual(try placeholderColor(), theme.colors.grayText)
        let defaultImage = try XCTUnwrap(LoomInputControl.preview(untinted.slot, size: size, scale: 2, theme: loomTheme)?.image)
        let tinted = try element(tint: "red")
        control.update(tinted.slot, theme: loomTheme, animated: false)
        XCTAssertEqual(try placeholderColor(), theme.colors.grayText)
        let tintOnlyImage = try XCTUnwrap(LoomInputControl.preview(tinted.slot, size: size, scale: 2, theme: loomTheme)?.image)
        XCTAssertEqual(tintOnlyImage.dataProvider?.data, defaultImage.dataProvider?.data)

        var customTheme = loomTheme
        for color in [PlatformColor(0xff0000), PlatformColor(0x00ff00)] {
            customTheme.colors["fieldPlaceholder"] = color.cgColor
            control.update(tinted.slot, theme: customTheme, animated: false)
            XCTAssertEqual(try placeholderColor()?.cgColor, color.cgColor)
            let customImage = try XCTUnwrap(LoomInputControl.preview(tinted.slot, size: size, scale: 2, theme: customTheme)?.image)
            XCTAssertNotEqual(customImage.dataProvider?.data, defaultImage.dataProvider?.data)
        }
        control.update(tinted.slot, theme: loomTheme, animated: false)
        XCTAssertEqual(try placeholderColor(), theme.colors.grayText)
    }
}
