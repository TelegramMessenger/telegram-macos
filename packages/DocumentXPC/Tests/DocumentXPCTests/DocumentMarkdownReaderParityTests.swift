import DocumentRecords
@testable import DocumentServer
import DocumentTextCore
import XCTest

@available(macOS 12.0, *)
final class DocumentMarkdownReaderParityTests: XCTestCase {
    private struct Generator: RandomNumberGenerator {
        var state: UInt64

        mutating func next() -> UInt64 {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return (state ^ (state >> 32)) &* 0xd6e8_feb8_6659_fd93
        }
    }

    private static let blocks = [
        "- ", "* ", "1. ", "2) ", "> ", "# ", "## ", "    ", "  ", " ", "\t", "\n", "\n\n", "```\n", "~~~ x\n", "---\n", "===\n", "***", "a\n", "b", "|", "| a | b |\n", "|-|:-:|\n", "-|-\n",
        "[a]: /u\n", "[b]: <https://example.org/x> 't'\n", "^[c]: d\n", "<div>\n", "</div>", "<!-- ", "-->", "<pre>\n", "</pre>", "x\ny", "\\",
    ]
    private static let inlines = [
        "*", "**", "***", "_", "__", "~", "~~", "`", "``", "[", "]", "(", ")", "![", "^[", "](u)", "](https://example.org/v 't')", "[a]", "[b][]", "[c]", "<b>", "</b>", "<x y='", "'", "\"", "\\", "&amp;", "&#42;", "&",
        ";", "a", "b", " ", "  \n", "\n", "é", "“", "🙂", "www.a.b ", "http://a.b ", "a@b.c", "_a", "!", "-", "<http://q.r>", "\u{a0}", "\\\n", "<!--", "--->", "<?", "?>", "<![CDATA[", "]]>",
    ]

    func testGeneratedDocumentsReadAsWithTheSystemReader() {
        var random = Generator(state: 3299), read = 0
        for count in 0 ..< 6_000 {
            let source = (0 ..< Int.random(in: 1 ... 18, using: &random)).map { _ in ((count + Int.random(in: 0 ... 2, using: &random)) % 3 == 0 ? Self.blocks : Self.inlines).randomElement(using: &random)! }.joined()
            let system = autoreleasepool { DocumentParser.importMarkdown(data: Data(source.utf8), sanitized: true) }, portable = DocumentMarkdownReader.read(source)
            XCTAssertEqual(portable?.text, system?.text, source.debugDescription)
            XCTAssertEqual(described(portable), described(system), source.debugDescription)
            read += portable == nil ? 0 : 1
        }
        XCTAssertGreaterThan(read, 5_000)
    }

    func testChosenDocumentsReadAsWithTheSystemReader() {
        let address = "https://a.com/" + String(repeating: "x", count: 1_000)
        for source in ["*a *b* c*", "[**bold**](https://a.com)", "[a]: https://a.com\n| a | b |\n|---|---|\n| 1 | 2 |\n\n[a]", "[x]: https://a.com/(\n\n[x]", "- [x] done", "a@b.c@d", "[a]: \(address)\n\n" + String(repeating: "[a] ", count: 1_000)] {
            let system = autoreleasepool { DocumentParser.importMarkdown(data: Data(source.utf8), sanitized: true) }, portable = DocumentMarkdownReader.read(source)
            XCTAssertNotNil(system, source.debugDescription)
            XCTAssertEqual(portable?.text, system?.text, source.debugDescription)
            XCTAssertEqual(described(portable), described(system), source.debugDescription)
        }
    }

    private func described(_ markdown: DocumentMarkdownText?) -> [String]? {
        markdown?.runs.map { run in
            "\(run.location)+\(run.length) \(run.inline) \(run.link ?? "") \(run.alternate ?? "") " + run.components.map { "\($0.identity):\($0.kind):\($0.value):\($0.hint ?? ""):\($0.columns)" }.joined(separator: " ")
        }
    }
}
