import Colors
import Foundation
import LoomCore
import XCTest
import CodeHighlightXPC
@testable import InstantPageRendering

final class CodeSyntaxTests: XCTestCase {
    private let font = LoomFont.systemFont(ofSize: 13)
    private lazy var theme = SyntaxterTheme(
        dark: false, textColor: .black, textFont: font, italicFont: font, mediumFont: font,
        themeKeys: ["function-definition": PlatformColor(0xff0000), "string": PlatformColor(0x00ff00),
                    "keyword": PlatformColor(0xff8000), "comment": PlatformColor(white: 0.5, alpha: 1)])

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
        XCTAssertEqual(theme.color(for: .function), PlatformColor(0xff0000))
        XCTAssertEqual(theme.color(for: .regex), PlatformColor(0x00ff00))
        XCTAssertEqual(theme.color(for: .variable), PlatformColor(0x00ff00))
        XCTAssertEqual(theme.color(for: .important), PlatformColor(0xff8000))
    }

    func testHighlightAppliesOnlyColorAndRequiresMatchingSource() {
        let text = InstantPageText(InstantPageSpan(face: .init("let ok", font: font)))
        let color = [(range: NSRange(0..<3), color: PlatformColor(0xff0000))]
        XCTAssertNil(text.highlighting(("var ok", color)))
        let result = text.highlighting(("let ok", color))
        XCTAssertEqual(result?.span(at: 0)?.color, PlatformColor(0xff0000))
        XCTAssertEqual(result?.span(at: 0)?.font, font)
        XCTAssertNil(result?.span(at: 3)?.color)
        XCTAssertEqual(result?.string, "let ok")
    }

    func testHighlightRequiresTheExactUTF16SliceBeforePainting() {
        var painted: [NSRange] = []
        func apply(_ code: String, _ range: NSRange, offset: Int) -> Bool {
            CodeSyntax.apply((code, [(range, .black)]), to: "a🐻e\u{301}", offset: offset) { range, _ in painted.append(range) }
        }
        let unit = NSRange(0..<1)
        for (code, offset) in [("\u{fffd}", 1), ("\u{fffd}", 2), ("é", 3), ("🐻", 1), ("a", Int.max)] {
            XCTAssertFalse(apply(code, unit, offset: offset))
        }
        XCTAssertFalse(apply("a", NSRange(location: 0, length: .max), offset: 0))
        XCTAssertTrue(painted.isEmpty)
        XCTAssertTrue(apply("🐻", NSRange(0..<2), offset: 1))
        XCTAssertTrue(apply("e\u{301}", unit, offset: 3))
        XCTAssertEqual(painted, [NSRange(1..<3), NSRange(3..<4)])
    }

    func testTokensCarryTheRangesAndKeysTheAttributedColouringUses() {
        let code = "let x = \"a\" // b"
        let spans = [
            CodeHighlightSpan(range: NSRange(0..<3), kind: .keyword),
            CodeHighlightSpan(range: NSRange(8..<11), kind: .string),
            CodeHighlightSpan(range: NSRange(12..<16), kind: .comment),
        ]
        let tokens = CodeSyntax.tokens(code: code, spans: spans)
        XCTAssertEqual(tokens, [
            CodeSyntaxToken(offset: 0, length: 3, key: "keyword"),
            CodeSyntaxToken(offset: 8, length: 3, key: "string"),
            CodeSyntaxToken(offset: 12, length: 4, key: "comment"),
        ])
        let highlighted = CodeSyntax.highlight(code: code, spans: spans, theme: theme)
        XCTAssertEqual(highlighted.spans.count, tokens.count)
        for (token, (range, color)) in zip(tokens, highlighted.spans) {
            XCTAssertEqual(range, NSRange(location: token.offset, length: token.length))
            XCTAssertEqual(color, theme.color(for: CodeHighlightTokenKind.allCases.first { $0.themeKey == token.key }!))
        }
        XCTAssertTrue(CodeSyntax.tokens(code: code, spans: [spans[1], spans[0]]).isEmpty)
        let split = CodeHighlightSpan(range: NSRange(3..<4), kind: .string)
        for invalid in [[spans[0], spans[0]], [spans[0], split], [spans[2]]] {
            XCTAssertTrue(CodeSyntax.tokens(code: "let🐻", spans: invalid).isEmpty)
            XCTAssertTrue(CodeSyntax.highlight(code: "let🐻", spans: invalid, theme: theme).spans.isEmpty)
            XCTAssertFalse(CodeSyntax.apply(("let🐻", invalid.map { ($0.range, .black) }), to: "let🐻", offset: 0) { _, _ in XCTFail("Partial highlight") })
        }
    }
}
