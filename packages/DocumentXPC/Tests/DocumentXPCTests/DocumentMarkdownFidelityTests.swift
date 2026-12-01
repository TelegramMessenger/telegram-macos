import XCTest
@testable import DocumentXPC
@testable import DocumentServer

@available(macOS 12.0, *)
final class DocumentMarkdownFidelityTests: XCTestCase {
    private struct Part: Equatable, CustomStringConvertible {
        let text: String
        let inline: UInt
        let leaf: Int?

        var description: String { "[\(String(format: "0x%x", inline)) \(leaf.map(String.init) ?? "-")]\(text)" }
    }

    private func parse(_ source: String, file: StaticString = #filePath, line: UInt = #line) -> DocumentMarkdownText? {
        let value = DocumentParser.importMarkdown(data: Data(source.utf8))
        XCTAssertNotNil(value, file: file, line: line)
        guard let value else { return nil }
        XCTAssertTrue(value.isValid, file: file, line: line)
        XCTAssertTrue(value.runs.allSatisfy { $0.inline <= 0x1ff }, file: file, line: line)
        XCTAssertNotNil(value.makeAttributedString(baseURL: nil), file: file, line: line)
        XCTAssertNotNil(DocumentWire.decode(DocumentMarkdownText.self, data: DocumentWire.encode(value))?.isValid, file: file, line: line)
        return value
    }

    private func parts(_ source: String, file: StaticString = #filePath, line: UInt = #line) -> [Part] {
        guard let value = parse(source, file: file, line: line) else { return [] }
        let text = value.text as NSString
        return value.runs.map { Part(text: text.substring(with: NSRange(location: $0.location, length: $0.length)), inline: $0.inline, leaf: $0.components.first?.kind) }
    }

    func testHTMLBlockTextIsKeptWithTagsStripped() {
        XCTAssertEqual(parts("<p align=\"center\">\n  <b>Project Title</b> renders text\n</p>\n\nRegular **text**."), [
            Part(text: "Project Title renders text", inline: 0, leaf: 0),
            Part(text: "Regular ", inline: 0, leaf: 0),
            Part(text: "text", inline: 2, leaf: 0),
            Part(text: ".", inline: 0, leaf: 0),
        ])
        XCTAssertEqual(parts("<details>\n<summary>Click to expand</summary>\n\nHidden **content**\n\n</details>"), [
            Part(text: "Click to expand", inline: 0, leaf: 0),
            Part(text: "Hidden ", inline: 0, leaf: 0),
            Part(text: "content", inline: 2, leaf: 0),
        ])
        XCTAssertEqual(parts("<div align=\"center\">\n# Not a heading inside div\nSome description\n</div>\n\nAfter"), [
            Part(text: "# Not a heading inside div Some description", inline: 0, leaf: 0),
            Part(text: "After", inline: 0, leaf: 0),
        ])
        XCTAssertEqual(parts("<table><tr><td>Cell A</td><td>Cell B</td></tr><tr><th>Cell C</th><td>Cell D</td></tr></table>\n\nAfter table"), [
            Part(text: "Cell A Cell B", inline: 0, leaf: 0),
            Part(text: "Cell C Cell D", inline: 0, leaf: 0),
            Part(text: "After table", inline: 0, leaf: 0),
        ])
        XCTAssertEqual(parts("<div>\n<p>One</p>\n<p>Two<br>Three</p>\n</div>"), [
            Part(text: "One", inline: 0, leaf: 0),
            Part(text: "Two", inline: 0, leaf: 0),
            Part(text: "Three", inline: 0, leaf: 0),
        ])
    }

    func testCommentsImagesScriptsAndStylesAreDropped() {
        XCTAssertEqual(parts("<!-- block comment -->\n\n# Title"), [Part(text: "Title", inline: 0, leaf: 1)])
        XCTAssertEqual(parts("<img src=\"https://example.org/x.png\" alt=\"Logo\">\n\nText"), [Part(text: "Text", inline: 0, leaf: 0)])
        XCTAssertEqual(parts("<script>document.write('<p>x</p>')</script>\n\nAfter script"), [Part(text: "After script", inline: 0, leaf: 0)])
        XCTAssertEqual(parts("<style>p > b { color: red }</style>\n\nAfter style"), [Part(text: "After style", inline: 0, leaf: 0)])
        XCTAssertEqual(parts("<div>Kept <!-- hidden <b>tag</b> --> text <img src=\"x.png\"> end</div>"), [Part(text: "Kept text end", inline: 0, leaf: 0)])
        XCTAssertEqual(parts("<div>Open <SCRIPT type=\"text/javascript\">alert(1)</Script > close</div>"), [Part(text: "Open close", inline: 0, leaf: 0)])
        XCTAssertEqual(parts("Before\n\n<script>never closed\n\nstill script"), [Part(text: "Before", inline: 0, leaf: 0)])
    }

    func testInlineHTMLIsUnchanged() throws {
        let source = "Before <!-- inline comment --> after and Line <u>two</u> <kbd>Ctrl</kbd>+<kbd>C</kbd>"
        let value = try XCTUnwrap(parse(source))
        let native = try NSAttributedString(markdown: Data(source.utf8), options: .init())
        XCTAssertEqual(value.text, native.string)
        XCTAssertEqual(value.text, "Before <!-- inline comment --> after and Line <u>two</u> <kbd>Ctrl</kbd>+<kbd>C</kbd>")
        XCTAssertEqual(value.runs.filter { $0.inline == 0x100 }.count, 7)
    }

    func testEntitiesPreformattedTextAndContainersSurvive() {
        XCTAssertEqual(parts("<p>a &amp; b &lt;c&gt; &#65;&#x42; &bogus; &#0; &nbsp;x</p>"), [Part(text: "a & b <c> AB &bogus; &#0; \u{a0}x", inline: 0, leaf: 0)])
        XCTAssertEqual(parts("<pre>\nlet  value = 1\n  return value\n</pre>"), [Part(text: "let  value = 1\n  return value", inline: 0, leaf: 5)])
        let quoted = parts("> <div>quoted</div>\n> more")
        XCTAssertEqual(quoted.map(\.text), ["quoted", "more"])
        XCTAssertEqual(parse("> <div>quoted</div>\n> more")?.runs.first?.components.map(\.kind), [0, 6])
        let item = parse("- item\n\n  <div>in item</div>\n- two")
        XCTAssertEqual(item?.runs.map(\.components).map { $0.map(\.kind) }, [[0, 4, 3], [0, 4, 3], [0, 4, 3]])
        XCTAssertEqual(item.map { value in value.runs.map { (value.text as NSString).substring(with: NSRange(location: $0.location, length: $0.length)) } }, ["item", "in item", "two"])
        XCTAssertEqual(parts("<p>emoji 👍🏽 &#x1F600;</p>").map(\.text), ["emoji 👍🏽 😀"])
    }

    func testSanitizedAndPreparedMarkdownKeepHTMLBlockText() throws {
        let source = "# Title\n\n<p align=\"center\"><a href=\"javascript:alert(1)\">Logo link</a></p>\n\n<details><summary>More</summary>\n\nBody\n</details>\n"
        let sanitized = try XCTUnwrap(DocumentParser.importMarkdown(data: Data(source.utf8), sanitized: true))
        XCTAssertTrue(sanitized.isSanitized)
        XCTAssertEqual(sanitized.text, "TitleLogo linkMoreBody")
        XCTAssertTrue(sanitized.runs.allSatisfy { $0.link == nil })
        let prepared = try XCTUnwrap(DocumentParser.importPreparedMarkdown(data: Data(source.utf8)))
        XCTAssertEqual(prepared.markdown.text, "TitleLogo linkMoreBody")
        let decoded = try XCTUnwrap(DocumentPreparedMarkdownWire.decode(XCTUnwrap(DocumentPreparedMarkdownWire.encode(prepared))))
        XCTAssertEqual(decoded.markdown.text, prepared.markdown.text)
    }

    func testHTMLBlockIdentitiesStayUniqueAndBounded() throws {
        let source = (0 ..< 300).map { "<p>Paragraph \($0)</p>\n\nText \($0)" }.joined(separator: "\n\n")
        let value = try XCTUnwrap(parse(source))
        XCTAssertEqual(value.runs.count, 600)
        let identities = value.runs.compactMap { $0.components.first?.identity }
        XCTAssertEqual(Set(identities).count, 600)
        XCTAssertTrue(identities.allSatisfy { $0 > 0 && $0 <= 100_000 })
    }

    func testUnterminatedMarkupStaysLinear() throws {
        let quotes = "<div>" + String(repeating: "<a title=\"x> ", count: 40_000) + "</div>"
        let brackets = "<div>" + String(repeating: "<b ", count: 60_000)
        for source in [quotes, brackets] {
            let start = ProcessInfo.processInfo.systemUptime
            let value = DocumentMarkdownHTML.blocks(source)
            XCTAssertLessThan(ProcessInfo.processInfo.systemUptime - start, 2)
            XCTAssertLessThanOrEqual(value.reduce(0) { $0 + $1.text.utf16.count }, source.utf16.count)
        }
    }
}
