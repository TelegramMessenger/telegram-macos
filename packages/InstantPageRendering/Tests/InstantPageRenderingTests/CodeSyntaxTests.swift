import Colors
import Cocoa
import XCTest
import CodeHighlightXPC
@testable import InstantPageRendering

final class CodeSyntaxTests: XCTestCase {
    func testHighlightCompletionMatchesTheDisplayedLanguageLabel() {
        let code = "let answer = 42"
        func key(_ language: String) -> InstantPageCodeHighlightKey { InstantPageCodeHighlightKey(code: code, language: language) }
        for (label, grammar) in [("C++", "cpp"), ("C#", "csharp"), ("F#", "fsharp")] {
            let completionKeys: Set = [key(grammar), key("diff-" + grammar)]
            XCTAssertTrue(completionKeys.contains(key(label)))
            XCTAssertTrue(completionKeys.contains(key("DiFf-" + label)))
            XCTAssertNotEqual(key(label), key("diff-" + label))
        }
        XCTAssertEqual(key(" Unknown ").language, "unknown")
    }

    func testChatPaletteKeepsItsTokenAliases() {
        let font = NSFont.systemFont(ofSize: 13)
        let theme = SyntaxterTheme(
            dark: false, textColor: PlatformColor(.labelColor), textFont: font, italicFont: font, mediumFont: font,
            themeKeys: ["function-definition": PlatformColor(0xff0000), "string": PlatformColor(0x00ff00), "keyword": PlatformColor(0xff8000)]
        )
        XCTAssertEqual(theme.color(for: .function), PlatformColor(0xff0000))
        XCTAssertEqual(theme.color(for: .regex), PlatformColor(0x00ff00))
        XCTAssertEqual(theme.color(for: .variable), PlatformColor(0x00ff00))
        XCTAssertEqual(theme.color(for: .important), PlatformColor(0xff8000))
    }

    func testHighlightAppliesOnlyColorAndRequiresMatchingSource() {
        let font = NSFont.systemFont(ofSize: 13)
        let text = InstantPageText(InstantPageSpan(face: .init("let ok", font: font)))
        let color = [(range: NSRange(0..<3), color: PlatformColor(0xff0000))]
        XCTAssertNil(text.highlighting(("var ok", color)))
        let result = text.highlighting(("let ok", color))
        XCTAssertEqual(result?.span(at: 0)?.color, PlatformColor(0xff0000))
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
                                   themeKeys: ["keyword": PlatformColor(0x0000ff), "string": PlatformColor(0x00ff00), "comment": PlatformColor(white: 0.5, alpha: 1)])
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
