import Colors
import XCTest
import AppKit
@testable import RichTextEditorViews
import RichTextEditorCore

@available(macOS 12, *)
final class StyleSheetTests: XCTestCase {
    func test_colorsFontsAppearanceAndChatSizes() {
        let cat = PlatformColor(.textBackgroundColor).rgba
        XCTAssertTrue((0...1).contains(cat.red) && (0...1).contains(cat.alpha))
        let back = RGBAColor(red: 0.2, green: 0.4, blue: 0.6, alpha: 0.8).platformColor.rgba
        XCTAssertEqual(back.red, 0.2, accuracy: 0.01)
        XCTAssertEqual(back.blue, 0.6, accuracy: 0.01)
        XCTAssertEqual(back.alpha, 0.8, accuracy: 0.01)

        let f = FontResolver.font(family: nil, size: 20, bold: true, italic: true) as NSFont
        XCTAssertEqual(f.pointSize, 20, accuracy: 0.5)
        XCTAssertTrue(f.fontDescriptor.symbolicTraits.contains(.bold))
        XCTAssertTrue(f.fontDescriptor.symbolicTraits.contains(.italic))

        let a = EditorAppearance.default
        XCTAssertEqual(a.caretColor, PlatformColor(NSColor.labelColor)); XCTAssertEqual(a.background, PlatformColor(NSColor.textBackgroundColor))
        XCTAssertEqual(a.linkColor, PlatformColor(NSColor.linkColor)); XCTAssertEqual(a.spoilerCoverColor, PlatformColor(NSColor.secondaryLabelColor))
        XCTAssertEqual(a.selectionFocused, PlatformColor(NSColor.selectedTextBackgroundColor))
        XCTAssertEqual(a.selectionUnfocused, PlatformColor(NSColor.unemphasizedSelectedTextBackgroundColor))
        XCTAssertEqual(a.inlineCodeBackground, PlatformColor(NSColor.systemGray.withAlphaComponent(0.15)))

        let sheet = StyleSheet.default
        for (style, size) in [
            (ParagraphStyleName.body, CGFloat(14)), (.heading1, 24), (.heading2, 22), (.heading3, 20),
            (.heading4, 19), (.heading5, 18), (.heading6, 17), (.caption, 12),
        ] {
            XCTAssertEqual(sheet.font(for: style, attributes: .plain).pointSize, size, accuracy: 0.5)
        }

        let h1 = sheet.font(for: .heading1, attributes: .plain) as NSFont
        let body = sheet.font(for: .body, attributes: .plain) as NSFont
        let boldH1 = sheet.font(for: .heading1, attributes: CharacterAttributes(bold: true)) as NSFont
        XCTAssertTrue(h1.fontName.contains("NewYork") && boldH1.fontName.contains("NewYork"))
        XCTAssertEqual(body.familyName, NSFont.systemFont(ofSize: body.pointSize).familyName)
        XCTAssertFalse(h1.fontDescriptor.symbolicTraits.contains(.bold))
        XCTAssertTrue(boldH1.fontDescriptor.symbolicTraits.contains(.bold))
        let weight = (h1.fontDescriptor.object(forKey: .traits) as? [NSFontDescriptor.TraitKey: Any])?[.weight] as? CGFloat ?? 0
        XCTAssertGreaterThan(weight, NSFont.Weight.regular.rawValue)

        XCTAssertGreaterThan(sheet.paragraphStyle(for: .body, attributes: .default).lineHeightMultiple, 1.0)
        XCTAssertGreaterThan(sheet.paragraphStyle(for: .caption, attributes: .default).lineHeightMultiple, 1.0)
        let h1ps = sheet.paragraphStyle(for: .heading1, attributes: .default)
        XCTAssertEqual(h1ps.spacingBefore, 0, accuracy: 0.001)
        XCTAssertEqual(h1ps.spacingAfter, 0, accuracy: 0.001)
    }
}
