import XCTest
@testable import DocumentXPC
@testable import DocumentServer

@available(macOS 12.0, *)
final class DocumentMarkdownFidelityTests: XCTestCase {
    private struct Part: Equatable { let text: String; let inline: UInt; let leaf: Int? }

    private func prepared(_ source: String) throws -> [String] {
        let value = try XCTUnwrap(DocumentParser.importPreparedMarkdown(data: Data(source.utf8)))
        return [value.markdown.text] + value.formulas.map(\.latex).sorted()
    }

    func testPreparedMarkdownReadsWindowsLineEndings() throws {
        for source in ["Hello world\n", "```\na $x$\n```\nend $z$\n", "$$\nx^2\n$$\n\ntext\n", String(repeating: String(repeating: "a", count: 50) + "\n", count: 700)] {
            XCTAssertEqual(try prepared(source.replacingOccurrences(of: "\n", with: "\r\n")), try prepared(source))
        }
        XCTAssertEqual(try prepared("Hello world\r\n"), ["Hello world"])
    }

    func testPricesStayTextBesideFormulas() throws {
        for source in ["Basic ($5) or Pro ($10)", "$5-$10", "$20,000 and $30,000"] { XCTAssertEqual(try prepared(source), [source]) }
        XCTAssertEqual(try prepared("$5 and $x$-axis, ($y$)"), ["$5 and TGMDMATH0TGMD-axis, (TGMDMATH1TGMD)", "x", "y"])
        XCTAssertEqual(try prepared("3$\\times$3 kernel"), ["3TGMDMATH0TGMD3 kernel", "\\times"])
    }

    private func parse(_ source: String) -> DocumentMarkdownText? {
        guard let value = DocumentParser.importMarkdown(data: Data(source.utf8)) else { XCTFail(); return nil }
        XCTAssertTrue(value.isValid)
        XCTAssertTrue(value.runs.allSatisfy { $0.inline <= 0x1ff })
        XCTAssertNotNil(value.makeAttributedString(baseURL: nil))
        XCTAssertNotNil(DocumentWire.decode(DocumentMarkdownText.self, data: DocumentWire.encode(value))?.isValid)
        return value
    }

    private func parts(_ source: String) -> [Part] {
        guard let value = parse(source) else { return [] }
        let text = value.text as NSString
        return value.runs.map { Part(text: text.substring(with: NSRange(location: $0.location, length: $0.length)), inline: $0.inline, leaf: $0.components.first?.kind) }
    }

    func testHTMLBlocksCommentsScriptsEntitiesAndContainers() throws {
        let cases: [(String, [Part])] = [
            ("<p align=\"center\">\n  <b>Project Title</b> renders text\n</p>\n\nRegular **text**.", [Part(text: "Project Title renders text", inline: 0, leaf: 0), Part(text: "Regular ", inline: 0, leaf: 0), Part(text: "text", inline: 2, leaf: 0), Part(text: ".", inline: 0, leaf: 0)]),
            ("<details>\n<summary>Click to expand</summary>\n\nHidden **content**\n\n</details>", [Part(text: "Click to expand", inline: 0, leaf: 0), Part(text: "Hidden ", inline: 0, leaf: 0), Part(text: "content", inline: 2, leaf: 0)]),
            ("<div align=\"center\">\n# Not a heading inside div\nSome description\n</div>\n\nAfter", [Part(text: "# Not a heading inside div Some description", inline: 0, leaf: 0), Part(text: "After", inline: 0, leaf: 0)]),
            ("<table><tr><td>Cell A</td><td>Cell B</td></tr><tr><th>Cell C</th><td>Cell D</td></tr></table>\n\nAfter table", [Part(text: "Cell A Cell B", inline: 0, leaf: 0), Part(text: "Cell C Cell D", inline: 0, leaf: 0), Part(text: "After table", inline: 0, leaf: 0)]),
            ("<div>\n<p>One</p>\n<p>Two<br>Three</p>\n</div>", [Part(text: "One", inline: 0, leaf: 0), Part(text: "Two", inline: 0, leaf: 0), Part(text: "Three", inline: 0, leaf: 0)]),
            ("<!-- block comment -->\n\n# Title", [Part(text: "Title", inline: 0, leaf: 1)]),
            ("<img src=\"https://example.org/x.png\" alt=\"Logo\">\n\nText", [Part(text: "Text", inline: 0, leaf: 0)]),
            ("<script>document.write('<p>x</p>')</script>\n\nAfter script", [Part(text: "After script", inline: 0, leaf: 0)]),
            ("<style>p > b { color: red }</style>\n\nAfter style", [Part(text: "After style", inline: 0, leaf: 0)]),
            ("<div>Kept <!-- hidden <b>tag</b> --> text <img src=\"x.png\"> end</div>", [Part(text: "Kept text end", inline: 0, leaf: 0)]),
            ("<div>Open <SCRIPT type=\"text/javascript\">alert(1)</Script > close</div>", [Part(text: "Open close", inline: 0, leaf: 0)]),
            ("Before\n\n<script>never closed\n\nstill script", [Part(text: "Before", inline: 0, leaf: 0)]),
            ("<p>a &amp; b &lt;c&gt; &#65;&#x42; &bogus; &#0; &nbsp;x</p>", [Part(text: "a & b <c> AB &bogus; &#0; \u{a0}x", inline: 0, leaf: 0)]),
            ("<p>Fast &mdash; &laquo;simple&raquo; &copy; 2026 &middot; 5 &times; 4 &rarr; 20&hellip;</p>", [Part(text: "Fast — «simple» © 2026 · 5 × 4 → 20…", inline: 0, leaf: 0)]),
            ("<pre>\nlet  value = 1\n  return value\n</pre>", [Part(text: "let  value = 1\n  return value", inline: 0, leaf: 5)]),
            ("<p>emoji 👍🏽 &#x1F600;</p>", [Part(text: "emoji 👍🏽 😀", inline: 0, leaf: 0)]),
        ]
        for (source, expected) in cases { XCTAssertEqual(parts(source), expected, source) }

        let inlineSource = "Before <!-- inline comment --> after and Line <u>two</u> <kbd>Ctrl</kbd>+<kbd>C</kbd>"
        let inlineValue = try XCTUnwrap(parse(inlineSource))
        XCTAssertEqual(inlineValue.text, try NSAttributedString(markdown: Data(inlineSource.utf8), options: .init()).string)
        XCTAssertEqual(inlineValue.runs.filter { $0.inline == 0x100 }.count, 7)

        XCTAssertEqual(parts("> <div>quoted</div>\n> more").map(\.text), ["quoted", "more"])
        XCTAssertEqual(parse("> <div>quoted</div>\n> more")?.runs.first?.components.map(\.kind), [0, 6])
        let item = parse("- item\n\n  <div>in item</div>\n- two")
        XCTAssertEqual(item?.runs.map { $0.components.map(\.kind) }, [[0, 4, 3], [0, 4, 3], [0, 4, 3]])
        XCTAssertEqual(item.map { v in v.runs.map { (v.text as NSString).substring(with: NSRange(location: $0.location, length: $0.length)) } }, ["item", "in item", "two"])
    }

    func testSanitizedPreparedUniqueIdentitiesAndUnterminatedMarkupBounds() throws {
        let source = "# Title\n\n<p align=\"center\"><a href=\"javascript:alert(1)\">Logo link</a></p>\n\n<details><summary>More</summary>\n\nBody\n</details>\n"
        let sanitized = try XCTUnwrap(DocumentParser.importMarkdown(data: Data(source.utf8), sanitized: true))
        XCTAssertTrue(sanitized.isSanitized)
        XCTAssertEqual(sanitized.text, "TitleLogo linkMoreBody")
        XCTAssertTrue(sanitized.runs.allSatisfy { $0.link == nil })
        let prepared = try XCTUnwrap(DocumentParser.importPreparedMarkdown(data: Data(source.utf8)))
        XCTAssertEqual(try XCTUnwrap(DocumentPreparedMarkdownWire.decode(XCTUnwrap(DocumentPreparedMarkdownWire.encode(prepared)))).markdown.text, "TitleLogo linkMoreBody")

        let many = try XCTUnwrap(parse((0 ..< 300).map { "<p>Paragraph \($0)</p>\n\nText \($0)" }.joined(separator: "\n\n")))
        let identities = many.runs.compactMap { $0.components.first?.identity }
        XCTAssertEqual(Set(identities).count, 600)
        XCTAssertTrue(identities.allSatisfy { $0 > 0 && $0 <= 100_000 })

        for malformed in ["<div>" + String(repeating: "<a title=\"x> ", count: 40_000) + "</div>", "<div>" + String(repeating: "<b ", count: 60_000)] {
            XCTAssertLessThanOrEqual(DocumentMarkdownHTML.blocks(malformed).reduce(0) { $0 + $1.text.utf16.count }, malformed.utf16.count)
        }
    }
}
