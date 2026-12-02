import XCTest
import AppKit
import InputTextView
import LoomCore
import LoomUI
import TelegramTheme
import TGModernGrowingTextView
import TGUIKit

final class LoomInputControlPlaceholderTests: XCTestCase {
    func testEditingColorOverridesRefreshAndClear() throws {
        UITestBootstrap.install()
        let node = Node(kind: .textField, props: [])
        let element = try XCTUnwrap(LoomRuntime(document: Document(nodes: [node])).root)
        let control = LoomInputControl(element, changed: { _ in })
        var fieldTheme = LoomTheme.light
        control.update(element, theme: fieldTheme, animated: false)
        let growing = try XCTUnwrap(control.view.subviews.compactMap { $0 as? TGModernGrowingTextView }.first)
        XCTAssertEqual(growing.inputView.insertionPointColor, theme.colors.indicatorColor)
        XCTAssertEqual(growing.linkColor, theme.colors.accent)

        fieldTheme.colors["fieldCaret"] = NSColor.white.cgColor
        fieldTheme.colors["fieldLink"] = NSColor.red.cgColor
        control.update(element, theme: fieldTheme, animated: false)
        XCTAssertEqual(growing.inputView.insertionPointColor.cgColor, NSColor.white.cgColor)
        XCTAssertEqual(growing.linkColor.cgColor, NSColor.red.cgColor)

        control.update(element, theme: .light, animated: false)
        XCTAssertEqual(growing.inputView.insertionPointColor, theme.colors.indicatorColor)
        XCTAssertEqual(growing.linkColor, theme.colors.accent)
    }

    func testPlaceholderColorOptInPreservesTintDefaults() throws {
        UITestBootstrap.install()
        let loomTheme = LoomTheme.light
        let size = CGSize(width: 180, height: 34)
        func element(tint: Value) -> Element {
            let node = Node(kind: .textField, props: [
                Prop(.placeholder, .constant("Placeholder")),
                Prop(.tint, .constant(tint)),
            ])
            return LoomRuntime(document: Document(nodes: [node])).root
        }

        let untinted = element(tint: .null)
        let control = LoomInputControl(untinted, changed: { _ in })
        control.view.frame.size = size

        func placeholderColor() throws -> NSColor? {
            let text = control.view.subviews.compactMap { $0 as? TGModernGrowingTextView }.first?.placeholderAttributedString
            let attributed = try XCTUnwrap(text)
            XCTAssertEqual(attributed.string, "Placeholder")
            return attributed.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor
        }

        control.update(untinted, theme: loomTheme, animated: false)
        XCTAssertEqual(try placeholderColor(), theme.colors.grayText)
        let defaultImage = try XCTUnwrap(LoomInputControl.preview(untinted, size: size, scale: 2, theme: loomTheme)?.image)
        let tinted = element(tint: "red")
        control.update(tinted, theme: loomTheme, animated: false)
        XCTAssertEqual(try placeholderColor(), theme.colors.grayText)
        let tintOnlyImage = try XCTUnwrap(LoomInputControl.preview(tinted, size: size, scale: 2, theme: loomTheme)?.image)
        XCTAssertEqual(tintOnlyImage.dataProvider?.data, defaultImage.dataProvider?.data)

        var customTheme = loomTheme
        for color in [NSColor.red, NSColor.green] {
            customTheme.colors["fieldPlaceholder"] = color.cgColor
            control.update(tinted, theme: customTheme, animated: false)
            XCTAssertEqual(try placeholderColor()?.cgColor, color.cgColor)
            let customImage = try XCTUnwrap(LoomInputControl.preview(tinted, size: size, scale: 2, theme: customTheme)?.image)
            XCTAssertNotEqual(customImage.dataProvider?.data, defaultImage.dataProvider?.data)
        }
        control.update(tinted, theme: loomTheme, animated: false)
        XCTAssertEqual(try placeholderColor(), theme.colors.grayText)
    }
}
