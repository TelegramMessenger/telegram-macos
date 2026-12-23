import DocumentRecords
import DocumentTextCore
import XCTest

final class DocumentTextCoreTests: XCTestCase {
    func testLockdownRewritesImagesAndHosts() throws {
        let labels = DocumentMarkdownLockdown(imageWithAlt: "{alt} (image from {host})", image: "(image from {host})")
        let sanitized = try XCTUnwrap(DocumentLockdownMarkdown.sanitize("[Example](https://www.example.org) ![Cat](https://images.org/cat.png) ![](https://images.org/a) <img src='https://evil.org'> [Unsafe](file:///tmp/a)", labels: labels))
        XCTAssertEqual(sanitized, "Example (example.org) Cat (image from images.org) (image from images.org)  Unsafe")
        XCTAssertNil(DocumentLockdownMarkdown.sanitize(String(repeating: "![a](https://example.org) ", count: 100), labels: .init(imageWithAlt: String(repeating: "x", count: 4096), image: "")))
        XCTAssertEqual(DocumentLockdownMarkdown.host("https://www.example.org/a"), "example.org")
        XCTAssertNil(DocumentLockdownMarkdown.host("file:///tmp/a"))
    }

    func testLockdownMarkdownParseDropsLinksAndKeepsLabels() throws {
        let labels = DocumentMarkdownLockdown(imageWithAlt: "{alt} (image from {host})", image: "(image from {host})")
        let transformed = try XCTUnwrap(DocumentInlineMarkdownParser.parse(data: Data("[Example](https://www.example.org) ![Cat](https://images.org/cat.png) ![](https://images.org/a) <img src='https://evil.org'> [Unsafe](file:///tmp/a)".utf8), arriving: false, lockdown: labels))
        XCTAssertEqual(transformed.text, "Example (example.org) Cat (image from images.org) (image from images.org)  Unsafe")
        XCTAssertTrue(transformed.entities.isEmpty)
        XCTAssertFalse(transformed.wantsPage)
        XCTAssertTrue(transformed.isValid)
        let brackets = String(repeating: "[", count: 10_000)
        XCTAssertEqual(DocumentInlineMarkdownParser.parse(data: Data(brackets.utf8), arriving: false, lockdown: labels)?.text, brackets)
        XCTAssertNil(DocumentInlineMarkdownParser.parse(data: Data(String(repeating: "[", count: 400_001).utf8), arriving: false, lockdown: labels))
        XCTAssertNil(DocumentInlineMarkdownParser.parse(data: Data("valid".utf8), arriving: false, lockdown: .init(imageWithAlt: String(repeating: "x", count: 4097), image: "")))
        let literal = try XCTUnwrap(DocumentInlineMarkdownParser.parse(data: Data("![{host} [Join](tg://login)](https://images.org/a) [Site](https://www.example.org)".utf8), arriving: false, lockdown: labels))
        XCTAssertFalse(literal.entities.contains { if case .TextUrl = $0.type { return true }; return false })
        XCTAssertFalse(literal.wantsPage)
    }

    func testRepresentativeMarkdownKeepsInlineMarkup() throws {
        let parsed = try XCTUnwrap(DocumentInlineMarkdownParser.parse(data: Data("**bold** [web](https://example.org)".utf8), arriving: false, display: false))
        XCTAssertEqual(parsed.text, "bold web")
        XCTAssertEqual(parsed.entities.map(\.type), [.Bold, .TextUrl(url: "https://example.org")])
        XCTAssertTrue(parsed.isValid)
        XCTAssertNil(DocumentInlineMarkdownParser.parse(data: Data(repeating: 65, count: 2_097_153), arriving: false))
        XCTAssertNil(DocumentInlineMarkdownParser.parse(data: Data([0xff, 0x00, 0xff]), arriving: false))
    }

    func testInlineLinkKeepsParenthesesInItsDestination() throws {
        let base = "https://en.wikipedia.org/wiki/"
        for (written, expected) in [
            ("Swift_(programming_language)", "Swift_(programming_language)"),
            ("A_(B_(C))", "A_(B_(C))"),
            (#"A\(B\)"#, "A(B)"),
            (#"A\)B"#, "A)B"),
            ("A%28B%29", "A%28B%29"),
        ] {
            let input = "😀 [Swift](\(base)\(written)))."
            for arriving in [false, true] {
                let value = try XCTUnwrap(DocumentInlineMarkdownParser.parse(data: Data(input.utf8), arriving: arriving))
                XCTAssertEqual(value.text, "😀 Swift).")
                XCTAssertEqual(value.entities.map(\.type), [.TextUrl(url: base + expected)])
                XCTAssertEqual(value.entities.map(\.range), [3..<8])
            }
        }
        let incomplete = "[Swift](\(base)Swift_(language)"
        XCTAssertEqual(DocumentInlineMarkdownParser.parse(data: Data(incomplete.utf8), arriving: true)?.text, incomplete)
        for separator in [" ", "\t", "\u{a0}", "\u{e0001}"] {
            let adjacent = "\(incomplete)\(separator)[B](\(base)B_(two)) [C](\(base)C)) tail"
            let value = try XCTUnwrap(DocumentInlineMarkdownParser.parse(data: Data(adjacent.utf8), arriving: false))
            XCTAssertEqual(value.text, "\(incomplete)\(separator)B C) tail")
            XCTAssertEqual(value.entities.suffix(2).map(\.type), [.TextUrl(url: base + "B_(two)"), .TextUrl(url: base + "C")])
        }
    }

    func testFencedCodeTrimsCompleteLineEndings() throws {
        for separator in ["\n", "\r\n"] {
            let code = "one" + separator + "😀"
            let input = ["```swift", code, "", "```"].joined(separator: separator)
            let parsed = try XCTUnwrap(DocumentInlineMarkdownParser.parse(data: Data(input.utf8), arriving: false))
            XCTAssertEqual(parsed.text, code)
            XCTAssertEqual(parsed.entities.map(\.type), [.Pre(language: "swift")])
            XCTAssertEqual(parsed.entities.first?.range, 0 ..< code.utf16.count)
        }
    }

    func testExplicitHTMLBreaksPreserveBlankLinesBetweenBlocks() throws {
        let html = "<br>A<br><br/><b>😀</b><p>B</p><p>C</p>"
        for sanitized in [false, true] {
            let value = try XCTUnwrap(DocumentHTMLParser.importText(data: Data(html.utf8), sanitized: sanitized))
            XCTAssertEqual(value.text, "\nA\n\n😀\nB\nC\n")
            XCTAssertEqual(value.runs.first(where: { $0.bold })?.location, 4)
        }
    }

    func testRepresentativeSanitizedHTMLKeepsTextAndSafeLinks() throws {
        let html = Data("<p>Hello <b>bold</b> <a href=\"https://example.org\">site</a> 😀 Привет</p>".utf8)
        let value = try XCTUnwrap(DocumentHTMLParser.importText(data: html, sanitized: true))
        XCTAssertTrue(value.isSanitized)
        XCTAssertTrue(value.text.contains("Hello"))
        XCTAssertTrue(value.text.contains("bold"))
        XCTAssertTrue(value.text.contains("site"))
        XCTAssertTrue(value.text.contains("😀 Привет"))
        XCTAssertTrue(value.runs.contains { $0.bold && value.text.utf16.count >= $0.location + $0.length })
        XCTAssertEqual(value.runs.compactMap(\.link), ["https://example.org"])
        XCTAssertTrue(value.runs.allSatisfy { $0.attachment == nil })
        XCTAssertFalse(value.text.contains("\u{fffc}"))
    }

    func testSanitizedHTMLDropsExternalResourcesAndEmbeddedContent() throws {
        let html = Data("<p>Keep</p><img src=\"https://evil.example/x.png\"><script>alert(1)</script><iframe src=\"https://evil.example\"></iframe><object data=\"https://evil.example/a\"></object><p><a href=\"javascript:alert(1)\">bad</a> <a href=\"file:///etc/passwd\">file</a></p>".utf8)
        let value = try XCTUnwrap(DocumentHTMLParser.importText(data: html, sanitized: true))
        XCTAssertTrue(value.isSanitized)
        XCTAssertTrue(value.text.contains("Keep"))
        XCTAssertTrue(value.text.contains("bad"))
        XCTAssertTrue(value.text.contains("file"))
        XCTAssertFalse(value.text.contains("alert"))
        XCTAssertFalse(value.text.contains("\u{fffc}"))
        XCTAssertTrue(value.runs.allSatisfy { $0.attachment == nil && $0.link == nil })
        XCTAssertNil(DocumentHTMLParser.importText(data: Data("<p>".utf8) + Data(repeating: 65, count: DocumentTextPolicy.maximumInputBytes), sanitized: true))
        XCTAssertNil(DocumentHTMLParser.importText(data: Data(), sanitized: true))
        XCTAssertNil(DocumentHTMLParser.importText(data: Data([0xff, 0xfe, 0x00]), sanitized: true))
        let slashed = try XCTUnwrap(DocumentHTMLParser.importText(data: Data("<p>Keep</p><script/>alert(1)</script><script src=\"https://evil.example\"/>alert(2)</script><p>End</p>".utf8), sanitized: true))
        XCTAssertTrue(slashed.text.contains("Keep"))
        XCTAssertTrue(slashed.text.contains("End"))
        XCTAssertFalse(slashed.text.contains("alert"))
    }

    func testUnclosedTagsStayLinear() throws {
        let html = String(repeating: "<a", count: 200_000)
        let value = try XCTUnwrap(DocumentHTMLParser.importText(data: Data(html.utf8), sanitized: true))
        XCTAssertEqual(value.text, html)
    }

    func testSlashOnAnchorsKeepsTheLink() throws {
        let value = try XCTUnwrap(DocumentHTMLParser.importText(data: Data("<b><a href=\"https://example.org\"/>site</a></b>".utf8), sanitized: true))
        XCTAssertEqual(value.text, "site")
        XCTAssertEqual(value.runs.compactMap(\.link), ["https://example.org"])
        XCTAssertTrue(value.runs.contains { $0.bold && $0.link == "https://example.org" })
    }

    func testOptionalListItemEndTagsStayWithinNestingLimit() throws {
        let html = (1 ... 65).map { "<li>item\($0)" }.joined()
        let value = try XCTUnwrap(DocumentHTMLParser.importText(data: Data(html.utf8), sanitized: true))
        XCTAssertTrue(value.text.contains("item1"))
        XCTAssertTrue(value.text.contains("item65"))
    }

    func testClosingTagsPopOnlyMatchingElements() throws {
        let stray = try XCTUnwrap(DocumentHTMLParser.importText(data: Data("<b>one</p> two</b>".utf8), sanitized: true))
        XCTAssertTrue(stray.text.contains("one"))
        XCTAssertTrue(stray.text.contains("two"))
        XCTAssertFalse(stray.runs.contains { !$0.bold })
        let rule = try XCTUnwrap(DocumentHTMLParser.importText(data: Data("<b>one</hr>two</b>".utf8), sanitized: true))
        XCTAssertTrue(rule.text.contains("one"))
        XCTAssertTrue(rule.text.contains("two"))
        XCTAssertFalse(rule.runs.contains { !$0.bold })
        let wrap = try XCTUnwrap(DocumentHTMLParser.importText(data: Data("<b>one</wbr>two</b>".utf8), sanitized: true))
        XCTAssertTrue(wrap.text.contains("one"))
        XCTAssertTrue(wrap.text.contains("two"))
        XCTAssertFalse(wrap.runs.contains { !$0.bold })
    }

    func testHeadEndsAtBodyWithoutHeadClose() throws {
        let value = try XCTUnwrap(DocumentHTMLParser.importText(data: Data("<html><head><title>T</title><body>Hello".utf8), sanitized: true))
        XCTAssertEqual(value.text, "Hello")
        XCTAssertFalse(value.text.contains("T"))
    }

    func testIndentedHTMLDropsLeadingLineAndCellWhitespace() throws {
        let blocks = try XCTUnwrap(DocumentHTMLParser.importText(data: Data("<div>\n  one\n</div>\n<div>\n  two\n</div>".utf8), sanitized: true))
        XCTAssertEqual(blocks.text, "one\ntwo\n")
        let lineBreak = try XCTUnwrap(DocumentHTMLParser.importText(data: Data("<p>one<br>\n  two</p>".utf8), sanitized: true))
        XCTAssertEqual(lineBreak.text, "one\ntwo\n")
        let inlineAfterBreak = try XCTUnwrap(DocumentHTMLParser.importText(data: Data("<div>\n  one\n</div>\n<div>\n  <span>  two</span>\n</div>".utf8), sanitized: true))
        XCTAssertEqual(inlineAfterBreak.text, "one\ntwo\n")
        let table = try XCTUnwrap(DocumentHTMLParser.importText(data: Data("<table>\n  <tr>\n    <td>\n      one\n    </td>\n    <td>\n      two\n    </td>\n  </tr>\n</table>".utf8), sanitized: true))
        XCTAssertEqual(table.text, "one\ttwo\n")
        let inlineCell = try XCTUnwrap(DocumentHTMLParser.importText(data: Data("<tr><td>one</td><td>  two</td></tr>".utf8), sanitized: true))
        XCTAssertEqual(inlineCell.text, "one\ttwo\n")
        let pre = try XCTUnwrap(DocumentHTMLParser.importText(data: Data("<pre>  one\n  two</pre>\n<div>\n  three</div>".utf8), sanitized: true))
        XCTAssertEqual(pre.text, "  one\n  two\nthree\n")
        let nbsp = try XCTUnwrap(DocumentHTMLParser.importText(data: Data("<div>\n  &nbsp;one\n</div>\n<div>\n  &nbsp; two\n</div>".utf8), sanitized: true))
        XCTAssertEqual(nbsp.text, "\u{a0}one\n\u{a0} two\n")
        let inlineSpace = try XCTUnwrap(DocumentHTMLParser.importText(data: Data("<p><b>one</b> <i>two</i></p>".utf8), sanitized: true))
        XCTAssertEqual(inlineSpace.text, "one two\n")
    }

    func testHostValidationRejectsAttachmentsAndUnsafeSchemes() {
        for link in ["file:///tmp/a", "javascript:alert(1)", "data:text/plain,a", "mailto:a@b", "relative", " https://example.org", "https://", "https://example.org/\n"] {
            let value = DocumentAttributedText(text: "x", runs: [.init(location: 0, length: 1, link: link)])
            XCTAssertFalse(value.isSanitized, link)
        }
        XCTAssertFalse(DocumentAttributedText(text: "\u{fffc}", runs: [.init(location: 0, length: 1, attachment: .init(data: Data(), filename: "a"))]).isSanitized)
        XCTAssertFalse(DocumentAttributedText(text: String(repeating: "a", count: 400_001), runs: []).isSanitized)
        XCTAssertTrue(DocumentAttributedText(text: "hello", runs: []).isSanitized)
        XCTAssertNil(DocumentTextPolicy.safeLink("javascript:alert(1)"))
        XCTAssertEqual(DocumentTextPolicy.safeLink("https://example.org"), "https://example.org")
    }
}
