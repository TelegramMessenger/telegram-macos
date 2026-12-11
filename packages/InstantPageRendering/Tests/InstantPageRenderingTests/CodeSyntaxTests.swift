import Cocoa
import XCTest
@testable import InstantPageRendering

final class CodeSyntaxTests: XCTestCase {
    func testChatPaletteKeepsItsTokenAliases() {
        let font = NSFont.systemFont(ofSize: 13)
        let theme = SyntaxterTheme(
            dark: false, textColor: .labelColor, textFont: font, italicFont: font, mediumFont: font,
            themeKeys: ["function-definition": .red, "string": .green, "keyword": .orange]
        )
        XCTAssertEqual(theme.color(for: .function), .red)
        XCTAssertEqual(theme.color(for: .regex), .green)
        XCTAssertEqual(theme.color(for: .variable), .green)
        XCTAssertEqual(theme.color(for: .important), .orange)
    }

    func testHighlightAppliesOnlyColorAndRequiresMatchingSource() {
        let font = NSFont.systemFont(ofSize: 13)
        let text = NSMutableAttributedString(string: "let ok", attributes: [.font: font])
        let code = NSAttributedString(string: "let", attributes: [.font: NSFont.boldSystemFont(ofSize: 20), .foregroundColor: NSColor.red])
        CodeSyntax.apply(code, to: text, offset: 1)
        XCTAssertNil(text.attribute(.foregroundColor, at: 0, effectiveRange: nil))

        CodeSyntax.apply(code, to: text, offset: 0)
        XCTAssertEqual(text.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor, .red)
        XCTAssertEqual(text.attribute(.font, at: 0, effectiveRange: nil) as? NSFont, font)
        XCTAssertNil(text.attribute(.foregroundColor, at: 3, effectiveRange: nil))
        XCTAssertEqual(text.string, "let ok")
    }
}
