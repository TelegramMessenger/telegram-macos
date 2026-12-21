import Cocoa
import XCTest
import CodeHighlightXPC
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
        let text = InstantPageText(InstantPageSpan(face: .init("let ok", font: font)))
        let color = [(range: NSRange(0..<3), color: NSColor.red)]
        XCTAssertNil(text.highlighting(("var ok", color)))
        let result = text.highlighting(("let ok", color))
        XCTAssertEqual(result?.span(at: 0)?.color, .red)
        XCTAssertEqual(result?.span(at: 0)?.font, font)
        XCTAssertNil(result?.span(at: 3)?.color)
        XCTAssertEqual(result?.string, "let ok")
    }

    func testTokensCarryTheRangesAndKeysTheAttributedColouringUses() {
        let code = "let x = \"a\" // b"
        let spans = [
            CodeHighlightSpan(range: NSRange(location: 0, length: 3), kind: .keyword),
            CodeHighlightSpan(range: NSRange(location: 8, length: 3), kind: .string),
            CodeHighlightSpan(range: NSRange(location: 12, length: 4), kind: .comment),
        ]
        let tokens = CodeSyntax.tokens(code: code, spans: spans)
        XCTAssertEqual(tokens, [
            CodeSyntaxToken(offset: 0, length: 3, key: "keyword"),
            CodeSyntaxToken(offset: 8, length: 3, key: "string"),
            CodeSyntaxToken(offset: 12, length: 4, key: "comment"),
        ])
        let font = NSFont.systemFont(ofSize: 13)
        let theme = SyntaxterTheme(dark: false, textColor: .black, textFont: font, italicFont: font, mediumFont: font,
                                   themeKeys: ["keyword": .blue, "string": .green, "comment": .gray])
        let highlighted = CodeSyntax.highlight(code: code, spans: spans, theme: theme)
        XCTAssertEqual(highlighted.spans.count, tokens.count)
        for (token, (range, color)) in zip(tokens, highlighted.spans) {
            XCTAssertEqual(range, NSRange(location: token.offset, length: token.length))
            XCTAssertEqual(color, theme.color(for: CodeHighlightTokenKind.allCases.first { $0.themeKey == token.key }!))
        }
        XCTAssertEqual(CodeSyntax.tokens(code: code, spans: [spans[1], spans[0]]), [])
        XCTAssertEqual(CodeSyntax.tokens(code: code, spans: [CodeHighlightSpan(range: NSRange(location: 15, length: 9), kind: .comment)]), [])
    }
}
