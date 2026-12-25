import Colors
import XCTest
import Foundation
import LoomCore
import PlatformServices
@testable import RichTextEditorViews
import RichTextEditorCore

@available(macOS 12, *)
final class StyleSheetTests: XCTestCase {
    func test_colorsFontsAppearanceAndChatSizes() {
        let cat = PlatformColor.system(.textBackground).rgba
        XCTAssertTrue((0...1).contains(cat.red) && (0...1).contains(cat.alpha))
        let back = RGBAColor(red: 0.2, green: 0.4, blue: 0.6, alpha: 0.8).platformColor.rgba
        XCTAssertEqual(back.red, 0.2, accuracy: 0.01)
        XCTAssertEqual(back.blue, 0.6, accuracy: 0.01)
        XCTAssertEqual(back.alpha, 0.8, accuracy: 0.01)

        let f = FontResolver.font(family: nil, size: 20, bold: true, italic: true)
        XCTAssertEqual(f.pointSize, 20, accuracy: 0.5)
        XCTAssertTrue(f.isBold)
        XCTAssertTrue(f.isItalic)

        let a = EditorAppearance.default
        XCTAssertEqual(a.caretColor, PlatformColor.system(.label)); XCTAssertEqual(a.background, PlatformColor.system(.textBackground))
        XCTAssertEqual(a.linkColor, PlatformColor.system(.link)); XCTAssertEqual(a.spoilerCoverColor, PlatformColor.system(.secondaryLabel))
        XCTAssertEqual(a.selectionFocused, PlatformColor.system(.selection))
        XCTAssertEqual(a.selectionUnfocused, PlatformColor.system(.inactiveSelection))
        XCTAssertEqual(a.inlineCodeBackground, PlatformColor.system(.gray).withAlphaComponent(0.15))

        let sheet = StyleSheet.default
        for (style, size) in [
            (ParagraphStyleName.body, CGFloat(14)), (.heading1, 24), (.heading2, 22), (.heading3, 20),
            (.heading4, 19), (.heading5, 18), (.heading6, 17), (.caption, 12),
        ] {
            XCTAssertEqual(sheet.font(for: style, attributes: .plain).pointSize, size, accuracy: 0.5)
        }

        let h1 = sheet.font(for: .heading1, attributes: .plain)
        let body = sheet.font(for: .body, attributes: .plain)
        let boldH1 = sheet.font(for: .heading1, attributes: CharacterAttributes(bold: true))
        XCTAssertEqual(body.familyName, LoomFont.systemFont(ofSize: body.pointSize).familyName)
        XCTAssertFalse(h1.isBold)
        XCTAssertTrue(boldH1.isBold)
        XCTAssertGreaterThan(h1.weight, LoomFontWeight.regular)

        XCTAssertGreaterThan(sheet.paragraphStyle(for: .body, attributes: .default).lineHeightMultiple, 1.0)
        XCTAssertGreaterThan(sheet.paragraphStyle(for: .caption, attributes: .default).lineHeightMultiple, 1.0)
        let h1ps = sheet.paragraphStyle(for: .heading1, attributes: .default)
        XCTAssertEqual(h1ps.spacingBefore, 0, accuracy: 0.001)
        XCTAssertEqual(h1ps.spacingAfter, 0, accuracy: 0.001)
    }
}
