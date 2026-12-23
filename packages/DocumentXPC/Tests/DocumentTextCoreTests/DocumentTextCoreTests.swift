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

    func testLockdownReplacesLinksWithParenthesesWhole() throws {
        let labels = DocumentMarkdownLockdown(imageWithAlt: "{alt} (image from {host})", image: "(image from {host})")
        for (source, text) in [
            ("[Swift](https://en.wikipedia.org/wiki/Swift_(programming_language)) is", "Swift (en.wikipedia.org) is"),
            ("![A](https://en.wikipedia.org/wiki/A_(B_(C)).png) x", "A (image from en.wikipedia.org) x"),
            (#"[A](https://example.org/A\)B) x"#, "A (example.org) x"),
            (#"![A](https://example.org/\(A) x"#, "A (image from example.org) x"),
            (#"[A](https://a\(b\).org/) x"#, "A (a(b).org) x"),
            (#"[A](<https://example.org/(a)> "(b) c" ) x"#, "A (example.org) x"),
            ("([A](https://example.org/a) (b))", "(A (example.org) (b))"),
            ("[A](https://example.org/a(b) c", "A (example.org) c"),
            ("[A](https://example.org/" + String(repeating: "a", count: 99) + "((", nil),
            ("[A](https://example.org/" + String(repeating: "\\a", count: 150_000) + ") x", "A (example.org) x"),
        ] {
            XCTAssertEqual(DocumentLockdownMarkdown.sanitize(source, labels: labels), text ?? source)
        }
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

    func testLockdownKeepsCodeAsWritten() throws {
        let labels = DocumentMarkdownLockdown(imageWithAlt: "{alt} (image from {host})", image: "(image from {host})")
        let link = "[Site](https://www.example.org)", code = "handlers[i](event)\n![Cat](https://images.org/a) <img src='https://evil.org'>"
        for (source, text, kinds) in [
            ("Call `handlers[i](event)` or \(link):\n```js\n\(code)\n```\n\(link)", "Call handlers[i](event) or Site (example.org):\n\(code)\nSite (example.org)", [.Code, .Pre(language: "js")]),
            ("\(link)\n \t```\n\(code)", "Site (example.org)\n \t\(code)", [.Pre(language: nil)]),
            ("\(link) ```\nhandlers[i](event)\n``` \(link)", "Site (example.org) handlers[i](event) Site (example.org)", [.Pre(language: nil)]),
            ("a ``` \(link) ` \(link)", "a `` \(link)  Site (example.org)", [.Code]),
            ("a ` \(link)\nb `` \(link)", "a ` Site (example.org)\nb `` Site (example.org)", []),
            ("[a `b`](https://www.example.org) `c`", "a b (example.org) c", [.Code, .Code]),
        ] as [(String, String, [DocumentInlineMarkdown.Entity.Kind])] {
            for arriving in [false, true] {
                let value = try XCTUnwrap(DocumentInlineMarkdownParser.parse(data: Data(source.utf8), arriving: arriving, lockdown: labels))
                XCTAssertEqual(value.text, text)
                XCTAssertEqual(value.entities.map(\.type), kinds, source)
            }
        }
    }

    func testBracketsBeforeAnInlineLinkStayOutOfItsText() throws {
        let link = "[web](https://example.org)"
        let cases = [
            ("See [1] and \(link)", "See [1] and web", "web"),
            ("[ ] \(link)", "[ ] web", "web"),
            ("[[a](https://example.org)]", "[a]", "a"),
            ("[a [b] c](https://example.org)", "a [b] c", "a [b] c"),
            ("[`[[`](https://example.org)", "`[[`", "`[[`"),
            ("[``a[``](https://example.org)", "``a[``", "``a[``"),
            ("[a ` [b](https://example.org)", "[a ` b", "b"),
            (#"[a \] b](https://example.org)"#, #"a \] b"#, #"a \] b"#),
            (#"[\[0, 1)](https://example.org)"#, #"\[0, 1)"#, #"\[0, 1)"#),
        ]
        for (source, text, label) in cases {
            let parsed = try XCTUnwrap(DocumentInlineMarkdownParser.parse(data: Data(source.utf8), arriving: false, display: false), source)
            XCTAssertEqual(parsed.text, text)
            let range = try XCTUnwrap(parsed.entities.first).range
            XCTAssertEqual(String(decoding: Array(parsed.text.utf16)[range], as: UTF16.self), label)
            XCTAssertEqual(parsed.entities.count, 1)
        }
    }

    func testManyBracketsBeforeAnInlineLinkAreReadOnce() throws {
        let brackets = String(repeating: "[", count: 200_000)
        let parsed = try XCTUnwrap(DocumentInlineMarkdownParser.parse(data: Data((brackets + "web](https://example.org)").utf8), arriving: false, display: false))
        XCTAssertEqual(parsed.text.utf16.count, 200_002)
        XCTAssertEqual(parsed.entities.count, 1)
    }

    func testRepresentativeMarkdownKeepsInlineMarkup() throws {
        let parsed = try XCTUnwrap(DocumentInlineMarkdownParser.parse(data: Data("**bold** [web](https://example.org)".utf8), arriving: false, display: false))
        XCTAssertEqual(parsed.text, "bold web")
        XCTAssertEqual(parsed.entities.map(\.type), [.Bold, .TextUrl(url: "https://example.org")])
        XCTAssertTrue(parsed.isValid)
        XCTAssertNil(DocumentInlineMarkdownParser.parse(data: Data(repeating: 65, count: 2_097_153), arriving: false))
        XCTAssertNil(DocumentInlineMarkdownParser.parse(data: Data([0xff, 0x00, 0xff]), arriving: false))
    }

    func testDoubleUnderscoresInsideNamesAndLinksStay() throws {
        func parse(_ source: String) throws -> (text: String, italic: [String]) {
            let value = try XCTUnwrap(DocumentInlineMarkdownParser.parse(data: Data(source.utf8), arriving: false))
            let units = Array(value.text.utf16)
            return (value.text, value.entities.filter { $0.type == .Italic }.map { String(decoding: units[$0.range], as: UTF16.self) })
        }
        for source in [
            "Use card__title and card__body.", "filter(author__name=1, author__email=2)", "A__B__C", "1__2 and 3__4", "foo__bar__", "__foo__bar",
            "https://github.com/python/cpython/blob/main/Lib/asyncio/__init__.py", "(https://example.org/__a__/__b__), tg://resolve?domain=__a__",
        ] {
            let value = try parse(source)
            XCTAssertEqual(value.text, source)
            XCTAssertEqual(value.italic, [], source)
        }
        for (source, text, italic) in [
            ("__one__ and (__two words__).", "one and (two words).", ["one", "two words"]),
            ("__card__title__", "card__title", ["card__title"]),
            ("a__b __c__", "a__b c", ["c"]),
            ("note:__one__", "note:one", ["one"]),
            ("да__важно__да", "даважнода", ["важно"]),
            ("https://example.org/ __one__\nhttps://example.org/\n__two__", "https://example.org/ one\nhttps://example.org/\ntwo", ["one", "two"]),
            ("https://example.org/，__one__", "https://example.org/，one", ["one"]),
        ] {
            let value = try parse(source)
            XCTAssertEqual(value.text, text)
            XCTAssertEqual(value.italic, italic, source)
        }
        let line = String(repeating: " __a", count: 100_000)
        XCTAssertEqual(try parse(line).text, line)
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

    func testInlineStylesDecideAsInABrowser() throws {
        func styles(_ html: String) throws -> [String] {
            let value = try XCTUnwrap(DocumentHTMLParser.importText(data: Data(html.utf8), sanitized: true), html)
            let units = Array(value.text.utf16)
            return value.runs.map { run in
                let marks = [run.bold ? "b" : "", run.italic ? "i" : "", run.underline == 1 ? "u" : "", run.strikethrough == 1 ? "s" : ""].joined()
                return String(decoding: units[run.location ..< run.location + run.length], as: UTF16.self).trimmingCharacters(in: .whitespacesAndNewlines) + ":" + marks
            }.filter { !$0.hasPrefix(":") }
        }
        let document = """
        <meta charset='utf-8'><b style="font-weight:normal;" id="docs-internal-guid-1"><p dir="ltr"><span style="font-size:11pt;font-weight:400;font-style:normal;text-decoration:none;">plain </span>\
        <span style="font-size:11pt;font-weight:700;">bold </span><span style="font-weight:400;font-style:italic;">italic </span><span style="text-decoration:underline;">under </span>\
        <span style="text-decoration:line-through;">struck</span></p></b>
        """
        XCTAssertEqual(try styles(document), ["plain:", "bold:b", "italic:i", "under:u", "struck:s"])
        for (html, expected) in [
            ("<b>a<span style=\"font-weight: Normal!important\">b</span>c</b>", ["a:b", "b:", "c:b"]),
            ("<span style='FONT-WEIGHT:BOLD'>a</span><span style=font-weight:599>b</span><span style=font-weight:600>c</span>", ["a:b", "b:", "c:b"]),
            ("<i style=\"font-style:normal\">a</i><p style=\"margin: 0; font-style: oblique\">b</p><p style=\"font-style: inherit\">c</p>", ["a:", "b:i", "c:"]),
            ("<u>a<s style=\"text-decoration:none\">b</s></u><u style=\"text-decoration-line: none\">c</u>", ["a:u", "b:u", "c:"]),
            ("<s>a<span style=\"text-decoration: underline\">b</span></s><span style=\"text-decoration: underline line-through red\">c</span>", ["a:s", "b:us", "c:us"]),
            ("<b style=\"mso-bidi-font-weight:normal;font-weight\">a</b><b style=\"font-weight:heavy\">b</b>", ["a:b", "b:b"]),
        ] {
            XCTAssertEqual(try styles(html), expected, html)
        }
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
