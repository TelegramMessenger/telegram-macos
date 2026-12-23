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
