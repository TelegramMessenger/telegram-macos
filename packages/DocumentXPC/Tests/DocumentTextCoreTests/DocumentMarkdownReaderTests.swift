import DocumentRecords
@testable import DocumentTextCore
import XCTest

@available(macOS 12.0, *)
final class DocumentMarkdownReaderTests: XCTestCase {
    private static let documents: [(source: String, runs: [String])] = [
        ("# One\nTwo\n===\n### Three ###\n####### Seven",
         ["One h1#1", "Two h1#2", "Three h3#3", "####### Seven p#4"]),
        ("one\ntwo  \nthree\\\nfour",
         ["one p#1", "  +64 p#1", "two p#1", "⏎ +128 p#1", "three p#1", "⏎ +128 p#1", "four p#1"]),
        ("*a* **b** ***c*** ~~d~~ `e` _f_ __g__",
         ["a +1 p#1", "  p#1", "b +2 p#1", "  p#1", "c +3 p#1", "  p#1", "d +32 p#1", "  p#1", "e +4 p#1", "  p#1", "f +1 p#1", "  p#1", "g +2 p#1"]),
        ("*a **b** c* **d *e* f**",
         ["a  +1 p#1", "b +3 p#1", " c +1 p#1", "  p#1", "d  +2 p#1", "e +3 p#1", " f +2 p#1"]),
        ("a*b*c a_b_c 2*3*4 ** x **",
         ["a p#1", "b +1 p#1", "c a_b_c 2 p#1", "3 +1 p#1", "4 ** x ** p#1"]),
        ("`` a`b `` `one\ntwo` ``open `c` `d`",
         ["a`b +4 p#1", "  p#1", "one two +4 p#1", " ``open  p#1", "c +4 p#1", " `d` p#1"]),
        ("- one\n- two\n\n  more\n  - deep\n    1. first\n    2. second\n- three",
         ["one p#3/li1#2/ul#1", "two p#5/li2#4/ul#1", "more p#6/li2#4/ul#1", "deep p#9/li1#8/ul#7/li2#4/ul#1", "first p#12/li1#11/ol#10/li1#8/ul#7/li2#4/ul#1", "second p#14/li2#13/ol#10/li1#8/ul#7/li2#4/ul#1", "three p#16/li3#15/ul#1"]),
        ("7. seven\n8. eight\n9) other list",
         ["seven p#3/li7#2/ol#1", "eight p#5/li8#4/ol#1", "other list p#8/li9#7/ol#6"]),
        ("- a\n+ b\n\n\n- [ ] task",
         ["a p#3/li1#2/ul#1", "b p#6/li1#5/ul#4", "[ ] task p#9/li1#8/ul#7"]),
        ("> quote\nlazy line\n> - item\n>\n> > deeper\n\nout",
         ["quote p#2/quote#1", "  +64 p#2/quote#1", "lazy line p#2/quote#1", "item p#5/li1#4/ul#3/quote#1", "deeper p#7/quote#6/quote#1", "out p#8"]),
        ("    code\n\n      more\n\ntext\n```swift extra\nlet a = \"<b>\"\n```\n~~~\nopen fence",
         ["code⏎⏎  more⏎ code#1", "text p#2", "let a = \"<b>\"⏎ code(swift extra)#3", "open fence⏎ code#4"]),
        ("***\ntext\n---\n___",
         ["⸻ rule#1", "text h2#2", "⸻ rule#3"]),
        ("| a | b | c |\n|:--|:-:|--:|\n| 1 | *2* | `x\\|y` |\n| only |\n\nafter",
         ["a cell#3/head#2/table[0, 1, 2]#1", "b cell1#4/head#2/table[0, 1, 2]#1", "c cell2#5/head#2/table[0, 1, 2]#1", "1 cell#7/row1#6/table[0, 1, 2]#1", "2 +1 cell1#8/row1#6/table[0, 1, 2]#1", "x|y +4 cell2#9/row1#6/table[0, 1, 2]#1", "only cell#11/row2#10/table[0, 1, 2]#1", "after p#14"]),
        ("not | a\n| table\n-|-|-",
         ["not | a p#1", "  +64 p#1", "| table p#1", "  +64 p#1", "-|-|- p#1"]),
        ("text\n| a |\n|---|\n| 1 |\n> quote",
         ["text p#1", "a cell#4/head#3/table[0]#2", "1 cell#6/row1#5/table[0]#2", "quote p#8/quote#7"]),
        ("[site](https://example.org/a \"Title\") [tag](tg://resolve?domain=test) [no](javascript:alert(1)) [file](file:///etc/passwd)",
         ["site →https://example.org/a «Title» p#1", "  p#1", "tag →tg://resolve?domain=test p#1", "  p#1", "no p#1", "  p#1", "file p#1"]),
        ("[full][Ref] [ref][] [ref] [missing]\n\n[REF]: <https://example.org/x y> 'T'\n[ref]: https://second.example",
         ["full →https://example.org/x%20y «T» p#1", "  p#1", "ref →https://example.org/x%20y «T» p#1", "  p#1", "ref →https://example.org/x%20y «T» p#1", " [missing] p#1"]),
        ("[ *a* `b`\nc ](https://example.org) ![alt *text*](https://example.org/p.png) ![](x)",
         [" a bc  →https://example.org p#1", "  p#1", "alt text p#1", "  p#1", "\u{fffc} p#1"]),
        ("[a [b](https://b.example) c](https://c.example) [x](https://example.org/(y)) [z](https://example.org/a\\)b)",
         ["[a  p#1", "b →https://b.example p#1", " c]( p#1", "https://c.example →https://c.example p#1", ")  p#1", "x →https://example.org/(y) p#1", "  p#1", "z →https://example.org/a)b p#1"]),
        ("<https://example.org/?a=1&b=2> <me@example.org> https://example.org/a_b. www.example.org/x) (www.example.org)",
         ["https://example.org/?a=1&b=2 →https://example.org/?a=1&b=2 p#1", "  p#1", "me@example.org p#1", "  p#1", "https://example.org/a_b →https://example.org/a_b p#1", ".  p#1", "www.example.org/x →http://www.example.org/x p#1", ") ( p#1", "www.example.org →http://www.example.org p#1", ") p#1"]),
        ("[пример](https://пример.рф/путь?q=ё#я) [space](<https://example.org/a b%20c%zz|d>)",
         ["пример →https://xn--e1afmkfd.xn--p1ai/%D0%BF%D1%83%D1%82%D1%8C?q=%D1%91#%D1%8F p#1", "  p#1", "space →https://example.org/a%20b%20c%25zz%7Cd p#1"]),
        ("[spaces](< https://example.org/a >) [marks](https://exam\u{200e}ple.org/\u{202b}b)",
         ["spaces →https://example.org/a p#1", "  p#1", "marks →https://example.org/b p#1"]),
        ("https://example.org/&amp; ftp://example.org x@example.org",
         ["https://example.org/ →https://example.org/ p#1", "&  p#1", "ftp://example.org p#1", "  p#1", "x@example.org p#1"]),
        ("&amp; &copy; &#65; &#x42; &#0; &nosuch; \\* \\a \\&amp;",
         ["& © A B \u{fffd} &nosuch; * \\a &amp; p#1"]),
        ("a <b>bold</b> <!-- note --> <br/> c <1",
         ["a  p#1", "<b> +256 p#1", "bold p#1", "</b> +256 p#1", "  p#1", "<!-- note --> +256 p#1", "  p#1", "<br/> +256 p#1", " c <1 p#1"]),
        ("<div>\n*raw*\n</div>\n\n<details>\n<summary>More</summary>\n\n**text**\n\n</details>\n<script>\nalert(1)\n\nx</script>\nend",
         ["*raw* p#3", "More p#4", "text +2 p#1", "x p#2", "</script> +256 p#2", "  +64 p#2", "end p#2"]),
        ("\u{feff}мир 你好 🙂\r\n\r\nстрока\rещё\0",
         ["мир 你好 🙂 p#1", "строка p#2", "  +64 p#2", "ещё\u{fffd} p#2"]),
        ("-\tone\n\n\ttwo\n1.\n\n   no",
         ["one p#3/li1#2/ul#1", "two p#4/li1#2/ul#1", "no p#7"]),
        ("^[plain](inflect: true) ^[kept] note^[1]",
         ["plain ^[kept] note^[1] p#1"]),
        ("[only]: https://example.org\n\n# \n\n>\n\n-",
         []),
        ("a\n-\n\n* * *\n- - x\n",
         ["a h2#1", "⸻ rule#2", "x p#7/li1#6/ul#5/li1#4/ul#3"]),
        ("\\# no\n#no\n # yes\n    # code\na\n    # text",
         ["# no p#1", "  +64 p#1", "#no p#1", "yes h1#2", "# code⏎ code#3", "a p#4", "  +64 p#4", "# text p#4"]),
    ]

    func testDocumentsReadAsOnTheMac() throws {
        for (source, runs) in Self.documents {
            XCTAssertEqual(try described(XCTUnwrap(DocumentMarkdownReader.read(source))), runs, source.debugDescription)
        }
    }

    private func described(_ markdown: DocumentMarkdownText) -> [String] {
        XCTAssertTrue(markdown.isSanitized)
        let names = ["p", "h", "ol", "ul", "li", "code", "quote", "rule", "table", "head", "row", "cell"], text = Array(markdown.text.utf16)
        return markdown.runs.map { run in
            let path = run.components.map { names[$0.kind] + ($0.value > 0 ? "\($0.value)" : "") + ($0.hint.map { "(\($0))" } ?? "") + ($0.columns.isEmpty ? "" : "\($0.columns)") + "#\($0.identity)" }
            let part = String(decoding: text[run.location ..< run.location + run.length], as: UTF16.self).replacingOccurrences(of: "\n", with: "⏎")
            return [part, run.inline > 0 ? "+\(run.inline)" : nil, run.link.map { "→" + $0 }, run.alternate.map { "«\($0)»" }, path.joined(separator: "/")].compactMap { $0 }.joined(separator: " ")
        }
    }

    func testAnUnknownNameStaysAsWrittenAndDeepListsKeepCounting() throws {
        XCTAssertEqual(DocumentMarkdownReader.read("&HilbertSpace; &amp &;")?.text, "&HilbertSpace; &amp &;")
        let nested = (0 ..< 12).map { String(repeating: "  ", count: $0) + "- a\n" }.joined() + "- b\n- c"
        XCTAssertEqual(try XCTUnwrap(DocumentMarkdownReader.read(nested)).runs.compactMap { $0.components.dropLast().last?.value }.suffix(3), [1, 2, 3])
    }

    func testWorkGrowsWithTheLengthOfHostileDocuments() {
        let repeated = Self.repeated.mapValues { unit in { (size: Int) in String(repeating: unit, count: size / unit.utf8.count) } }
        for (name, document) in Array(repeated) + Array(Self.shaped) {
            let steps = [2_000, 16_000].map { DocumentMarkdownReader.measured(document($0)).steps }
            XCTAssertLessThan(steps[0], 40 * 2_000, name)
            XCTAssertLessThan(steps[1], 9 * steps[0] + 1_000, name)
        }
    }

    private static let repeated = [
        "brackets": "[", "links": "[a](", "empty links": "[](a", "images": "![[]()", "pointed links": "[a](<b", "titles": "[a](b \"", "round titles": "[a](b (c ",
        "attributes": "^[a](", "labels": "^[a][b]", "emphasis": "*a **b ", "mixed emphasis": "*a_ ", "rule of three": "a**b", "three stars": "***a** ", "strikethrough": "~~a ~b ",
        "comments": "a <!-- ", "odd comments": "a<!--a---> ", "instructions": "a <?", "data": "a <![CDATA[", "declarations": "a <!A ", "tags": "<a b", "quoted tags": "<a b=\"", "closing tags": "</a ",
        "references": "&", "escapes": "\\", "code": "`a``b", "fences": "```\n", "sites": "www.a_b ", "addresses": "http://a", "mail": "a@", "mail schemes": "mailto:",
        "quotes": ">>>>>>>>a\n", "lists": "- a\n\n", "numbers": "1. a\n", "lazy lines": "> a\nb\n", "definitions": "[a]: u 'x\n", "table rows": "a|b\n", "table attempts": "a|b\n-|\n", "raw lines": "<a>\n", "tabs": "\t",
    ]

    private static let shaped: [String: (Int) -> String] = [
        "nested links": { String(repeating: "[", count: $0 / 2) + String(repeating: "]", count: $0 / 2) },
        "nested emphasis": { String(repeating: "*", count: $0 / 2) + "a" + String(repeating: "*", count: $0 / 2) },
        "growing code marks": { (1 ... Int(Double($0 * 2).squareRoot())).map { "e" + String(repeating: "`", count: $0) }.joined() },
        "nested lists": { size in String(repeating: (0 ..< 20).map { String(repeating: "  ", count: $0) + "* a\n" }.joined(), count: size / 460) },
        "definitions in use": { size in (0 ..< size / 24).map { "[a\($0)]: u\n" }.joined() + "\n" + String(repeating: "[a0] ", count: size / 12) },
        "underlined paragraph": { String(repeating: "a\n", count: $0 / 2) + "=" },
        "mail after a long name": { String(repeating: "a_", count: $0 / 2) + "@" },
        "brackets after a site": { "www.a.b/" + String(repeating: ")", count: $0) },
        "references after a site": { "www.a.b/" + String(repeating: "&a;", count: $0 / 3) },
        "raw text": { "<pre>\n" + String(repeating: "<-", count: $0 / 2) },
        "stars and tildes": { String(repeating: "*" + String(repeating: "~", count: 50), count: $0 / 51) },
    ]

    func testDocumentsBeyondTheLimitsAreRefused() {
        XCTAssertNotNil(DocumentMarkdownReader.read(String(repeating: ">", count: 127) + "a"))
        XCTAssertNil(DocumentMarkdownReader.read(String(repeating: ">", count: 129) + "a"))
        XCTAssertNil(DocumentMarkdownReader.read(String(repeating: "- ", count: 65) + "a"))
        XCTAssertNil(DocumentMarkdownReader.read(String(repeating: ">", count: 127) + "a\n" + String(repeating: "b\n", count: 20_000)))
        XCTAssertNil(DocumentMarkdownReader.read(String(repeating: "a\n\n", count: 20_001)))
        XCTAssertNil(DocumentMarkdownReader.read(String(repeating: "a", count: DocumentTextPolicy.maximumTextUnits + 1)))
        XCTAssertNil(DocumentMarkdownReader.read(""))
        let definition = "[a]: https://example.org/" + String(repeating: "u", count: 1_000) + "\n\n"
        let links = DocumentMarkdownReader.read(definition + String(repeating: "[a] ", count: 1_000))?.runs.compactMap(\.link).count
        XCTAssertEqual(links, 98)
    }

    func testAnAddressWithAnEscapedAtSignIsReadLikeAPlainOne() {
        let plain = DocumentMarkdownReader.read("see name@example.org now")
        XCTAssertEqual(plain?.runs.count, 3)
        for address in ["name\\@example.org", "name&#64;example.org"] {
            let markdown = DocumentMarkdownReader.read("see \(address) now")
            XCTAssertEqual(markdown?.text, plain?.text, address)
            XCTAssertEqual(markdown?.runs.map(\.length), plain?.runs.map(\.length), address)
        }
    }

    func testDeeplyNestedListsKeepTheirPath() throws {
        let markdown = try XCTUnwrap(DocumentMarkdownReader.read(String(repeating: "- ", count: 40) + "a\n\nb"))
        XCTAssertEqual(markdown.runs.map(\.components.count), [81, 1])
    }

    func testSimpleASCIIWebLinkMatchesURLAndSafeLinkOnGeneratedInputs() {
        func referenceSafeLink(_ value: String) -> String? {
            guard !value.isEmpty, value.utf8.count <= 8192,
                  !value.unicodeScalars.contains(where: DocumentTextPolicy.linkSeparators.contains),
                  let url = URL(string: value), let scheme = url.scheme?.lowercased(),
                  ["http", "https", "tg"].contains(scheme) else { return nil }
            if scheme != "tg", url.host?.isEmpty != false { return nil }
            return value
        }

        let schemes = ["https://", "http://", "tg://", "HTTPS://", "ftp://", "mailto:", "javascript:", "file://", " ", ""]
        let hosts = ["example.org", "www.telegram.org", "a-b.c1.io", "xn--e1afmkfd.xn--p1ai", "EXAMPLE.ORG", "127.0.0.1", "a..b", "-a.org", "a-.org", ".a.org", "a.org.", "example.org:8080", "user@example.org", "пример.рф", ""]
        let tails = ["", "/", "/p/42", "/a?x=1&y=2#top", "/a%20b", "/a%zz", "/a%2", "/#a#b", "/a b", "/a\nb", "/a\u{200e}b", "/a/(b)", "/a/b_c~1!$&'()*+,;=:@", "/<script>", "/привет"]

        var fastHits = 0
        var state: UInt64 = 0x7a9b_1122_3344_5566
        func pick(_ items: [String]) -> String {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return items[Int((state >> 33) % UInt64(items.count))]
        }

        var candidates: [String] = []
        for s in ["https://", "http://", "tg://"] {
            for h in ["example.org", "a-b.org", "a..b", "-a.org", "a-.org", "127.0.0.1", ""] {
                for t in ["", "/p/1?a=1#x", "/#a#b", "/a%20b", "/a%zz", "/a b"] {
                    candidates.append(s + h + t)
                }
            }
        }
        for _ in 0 ..< 500 {
            candidates.append(pick(schemes) + pick(hosts) + pick(tails))
        }

        for candidate in candidates {
            XCTAssertEqual(DocumentTextPolicy.safeLink(candidate), referenceSafeLink(candidate), candidate.debugDescription)
            if DocumentTextPolicy.isSimpleASCIIWebLink(candidate.utf8) {
                fastHits += 1
                XCTAssertEqual(URL(string: candidate)?.absoluteString, candidate, candidate.debugDescription)
                XCTAssertEqual(DocumentMarkdownLinks.encoded(Array(candidate.utf8)), candidate, candidate.debugDescription)
                XCTAssertEqual(referenceSafeLink(candidate), candidate, candidate.debugDescription)
            }
        }
        XCTAssertGreaterThan(fastHits, 25)
    }
}
