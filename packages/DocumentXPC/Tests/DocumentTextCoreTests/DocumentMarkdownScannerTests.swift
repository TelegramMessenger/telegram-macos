import DocumentRecords
@testable import DocumentTextCore
import XCTest

final class DocumentMarkdownScannerTests: XCTestCase {
    func testEveryResultIsTheSameAsBefore() throws {
        let patterns = [try XCTUnwrap(DocumentLockdownMarkdown.imageRegex), try XCTUnwrap(DocumentLockdownMarkdown.linkRegex)]
        var random = SeededGenerator(state: 2994)
        var positive: [String: Int] = [:]
        func compare<T: Equatable>(_ name: String, _ text: String, _ new: T, _ old: T, isPositive: Bool) {
            XCTAssertEqual(new, old, "\(name) \(text.debugDescription)")
            positive[name, default: 0] += isPositive ? 1 : 0
        }
        func compareAll(_ text: String) {
            let tags = Former.ranges(Former.tag, text)
            compare("tags", text, DocumentMarkdownScanner.rawTags(in: text).flatMap { [$0.range, $0.name] }, tags, isPositive: !tags.isEmpty)
            let hasFormula = Former.hasFormula(text)
            compare("formula", text, DocumentMarkdownScanner.hasFormula(Array(text.utf16)), hasFormula, isPositive: hasFormula)
            let isTable = !Former.ranges(Former.table, text).isEmpty
            compare("table", text, !Former.ranges(DocumentInlineMarkdownParser.tableSeparator, text).isEmpty, isTable, isPositive: isTable)
            let replaced = Former.replacingFormulas(in: text) { Former.accepts($0) ? "F" : nil }
            compare("inline", text, DocumentMarkdownScanner.replacingFormulas(in: text, maximumLength: 256) { Former.accepts($0) ? "F" : nil }, replaced, isPositive: replaced != text)
            let lines = Former.lines(text)
            var formulas = DocumentMarkdownBlockFormulas(lines)
            for start in lines.indices {
                let new = formulas.match(at: start, maximumLength: 4096).flatMap(Former.accepted)
                let old = Former.block(lines, at: start).flatMap(Former.accepted)
                compare("block", text, new, old, isPositive: old != nil)
            }
            for pattern in patterns {
                let links = Former.ranges(pattern, text)
                compare("links", text, Former.ranges(pattern, DocumentLockdownMarkdown.maskingUnclosedLinks(text)), links, isPositive: !links.isEmpty)
            }
        }
        var shared = [" ", "\t", "\n", "\r", "\r\n", "a", "1", "x^2", "\\", "`", "é", "\u{301}", "\u{FE0F}", "\u{A0}", "\u{2028}", "\u{2029}", "\u{85}", "👨‍👩‍👧", "🙂", "٣", "ß", "\u{0}"]
        #if canImport(Darwin)
        shared.append("\u{200D}")
        #endif
        let marks = [
            ["<", "</", "<a", "</a>", "<br/>", "<a-", ">", ">", ":", "-", "_", "\u{E33}", "\u{600}", "\u{AD}", "‿"],
            ["\\(", "\\)", "\\(", "\\)", "$", "$", "$", "_", "{", "``"],
            ["$$", "$$\n", "\\[", "\\[\n", "\\]", "\\]\n", "\n", "\n"],
            ["|", "---|", "|---", ":---", "----:|", "--", ":", " "],
            ["[a](", "![b](", "](", "(", ")", ")", "\\>", "\\)", "\\(", "<", ">", "\"", " \"t\"", "http://a.b", "```"],
        ]
        for index in 0 ..< 30_000 {
            let parts = marks[index % marks.count] + (0 ..< Int.random(in: 0 ... 4, using: &random)).compactMap { _ in shared.randomElement(using: &random) }
            compareAll((0 ..< Int.random(in: 1 ... (index % 50 < 5 ? 200 : 12), using: &random)).compactMap { _ in parts.randomElement(using: &random) }.joined())
        }
        let documents = ["# Title\n\nText with $x^2$, \\(y\\) and <b>bold</b>.\n\n| a | b |\n|---|:-:|\n| 1 | 2 |\n\n$$\n\\sum x\n$$\n\n\\[\n  a = b\n\\]\n\n```\n$$\n```\n[A](https://a.org/(b) \"c\") ![](http://d.org)\n"]
        for document in documents.flatMap({ [$0, $0.replacingOccurrences(of: "\n", with: "\r\n"), $0.replacingOccurrences(of: "\n", with: "\r")] }) {
            var scalars = Array(document.unicodeScalars)
            for _ in 0 ..< 200 {
                compareAll(String(String.UnicodeScalarView(scalars)))
                scalars.swapAt(Int.random(in: scalars.indices, using: &random), Int.random(in: scalars.indices, using: &random))
            }
        }
        for length in 4090 ... 4100 {
            for (open, close) in [("\\[", "\\]"), ("$$", "$$")] {
                for gap in ["\n", "\n \n", " z\n", "\n🙂é\n"] {
                    compareAll("\(open)\n\(open)\(gap)" + String(repeating: "x", count: length) + "\(gap)\(close)\n")
                }
            }
        }
        for length in 250 ... 260 {
            compareAll("\\(\\(🙂\\(" + String(repeating: "x", count: length) + "\\) $" + String(repeating: "y", count: length) + "$")
        }
        for (name, least) in ["tags": 1000, "formula": 1000, "table": 200, "inline": 1000, "block": 1000, "links": 1000] {
            XCTAssertGreaterThan(positive[name] ?? 0, least, name)
        }
    }

    func testWorkGrowsInStepWithTheText() {
        func units(_ name: String, _ part: String, prefix: String = "", suffix: String = "", scan: (Counted<UInt16>) -> Void) {
            assertLinear(name + " " + part.debugDescription, part.utf16.count) { Counted(Array((prefix + String(repeating: part, count: $0) + suffix).utf16)) } scan: { scan($0) }
        }
        for part in ["<a", "<a-", "<a:-", "<", "</a ", "<a\u{301}"] {
            units("tags", part) { _ = DocumentMarkdownScanner.rawTags($0) }
        }
        for part in ["\\(", "$_", "$a ", "\\(a", "$$", "\\\\(", "\\)\\("] {
            units("formula", part) { _ = DocumentMarkdownScanner.hasFormula($0) }
        }
        for part in ["[a](", "[a](b", "[a](<", "[a](()", "[a](\\>", "[a](b \"", "](", "[a](b\\)", " "] {
            units("links", part, prefix: "[a](") { _ = DocumentMarkdownScanner.unclosedLinks($0) }
        }
        for (part, suffix) in [("\\(", ""), ("\\(", "\\)"), ("$ ", ""), ("$a ", "$"), ("\\\\", "$"), ("\\(a", "\\)"), ("`\\(", ""), ("\\\\\\(", "")] {
            assertLinear("inline " + part.debugDescription, part.count) { Counted(Array(String(repeating: part, count: $0) + suffix)) } scan: {
                _ = DocumentMarkdownScanner.replacingFormulas($0, maximumLength: 256) { Former.accepts($0) ? "F" : nil }
            }
        }
        for (part, end) in [(["\\[\n"], []), (["$$ a\n"], []), (["\\[\n"], ["\\]\n"]), (["\\[\n", "$$ a\n"], ["\\]\n"]), (["\\[\n"], ["\\] a\n"]), (["\\[\n", "\n"], ["\\]\n"]), (["\\[\n", "\\]a\n"], [])] as [([String], [String])] {
            assertLinear("block \(part) \(end)", part.count) { count in Counted((0 ..< count).flatMap { _ in part } + Array(repeating: "\n", count: count) + end) } scan: { lines in
                var formulas = DocumentMarkdownBlockFormulas(lines)
                var line = 0
                while line < lines.count { line = formulas.match(at: line, maximumLength: 4096)?.nextLine ?? line + 1 }
            }
        }
    }

    func testLowerLimitDoesNotReadTheLinesAgain() {
        let lines = Counted(Array(repeating: "\\[\n", count: 1000) + Array(repeating: "\n", count: 100_000) + ["\\]\n"])
        var formulas = DocumentMarkdownBlockFormulas(lines)
        XCTAssertNil(formulas.match(at: 0, maximumLength: 2000))
        for start in 1 ..< 900 { XCTAssertNil(formulas.match(at: start, maximumLength: 100)) }
        XCTAssertLessThan(lines.reads.count, 400_000)
        XCTAssertEqual(formulas.match(at: 999, maximumLength: 100)?.nextLine, 101_001)
    }

    func testHTMLTagEndsWhereASearchOfItsOwnFindsTheEnd() {
        var random = SeededGenerator(state: 2994)
        let parts: [[Unicode.Scalar]] = ["<a", ">", "'", "\"", "''", "\"\"", " ", "é", "🙂", "\n"].map { Array($0.unicodeScalars) }
        var found = 0, missing = 0
        for _ in 0 ..< 20_000 {
            let scalars = (0 ..< Int.random(in: 0 ... 14, using: &random)).flatMap { _ in parts.randomElement(using: &random) ?? [] }
            let expected = (0 ... scalars.count).map { Former.tagEnd(scalars, from: $0) }
            XCTAssertEqual(DocumentMarkdownHTML.tagEnds(scalars).map { $0 < 0 ? nil : Int($0) }, expected, "\(scalars)")
            found += expected.filter { $0 != nil }.count
            missing += expected.filter { $0 == nil }.count
        }
        XCTAssertGreaterThan(found, 10_000)
        XCTAssertGreaterThan(missing, 10_000)
    }

    func testHTMLBlocks() {
        for (html, blocks) in [
            ("<p title='a > b'>One</p><p title=\"it's\">Two</p>", ["One", "Two"]),
            ("<p title='a>One</p>Two", ["One", "Two"]), ("<p title='<b>One</p>'>Two", ["Two"]), ("a <b 'c' d", ["a <b 'c' d"]),
            ("<pre>\r\n\n a\n\n b \r\n\n</pre>\n c", ["code: a\n\n b ", "c"]), ("<pre>\n\r\n</pre>", []), ("<pre>&#10;\na&#10;</pre>", ["code:a"]),
            ("<pre>a<br>\nb<div>\n</div></pre>", ["code:a", "code:b"]), ("<pre>\n<!-- a -->\nb", ["code:b"]),
            ("a<!-- b --> c <!-- d", ["a c"]), ("a<?b?>c<![CDATA[d]]>e<!doctype f>g<!h", ["aceg"]), ("a<!->b", ["a<!->b"]),
            ("a<script>b</scripts></ SCRIPT></SCRIPT c>d<style>e", ["ad"]), ("a<script>b</script", ["a"]), ("a<script>b</", ["a"]),
            ("<td>a<td>b<th>c</th></td>d", ["a b cd"]), ("<" + String(repeating: "b", count: 64) + ">a", ["a"]),
            ("<" + String(repeating: "b", count: 65) + ">", ["<" + String(repeating: "b", count: 65) + ">"]),
            ("&amp;&lt;&#65;&#x42;&#X43;&nbsp;&#0;&#xD800;&;&no;& a;", ["&<ABC\u{a0}&#0;&#xD800;&;&no;& a;"]),
            ("&#" + String(repeating: "0", count: 29) + "65;", ["A"]), ("&#" + String(repeating: "0", count: 30) + "65;", ["&#" + String(repeating: "0", count: 30) + "65;"]),
        ] as [(String, [String])] {
            XCTAssertEqual(DocumentMarkdownHTML.blocks(html).map { ($0.code ? "code:" : "") + $0.text }, blocks, html)
        }
        for html in ["<div>" + String(repeating: "<a title=\"x> ", count: 40_000) + "</div>", "<div>" + String(repeating: "<b ", count: 60_000)] {
            XCTAssertLessThanOrEqual(DocumentMarkdownHTML.blocks(html).reduce(0) { $0 + $1.text.utf16.count }, html.utf16.count)
        }
    }

    func testHTMLReadsEachPartOnlyAFewTimes() {
        for (part, end) in [("<a''", "'>'"), ("<a\"\"", "\">\""), ("<a'", ">"), ("<a ", ""), ("<", ""), ("</", ""), ("<pre>", ""), ("\n", "</pre>"), ("&", ""), ("&a", ""), ("<!-", ""), ("<!--", ""), ("<!a", ""), ("<?", ""), ("<![CDATA", ""), ("</s", ""), ("<script>", ""), ("</script ", ""), ("<" + String(repeating: "a", count: 70), "")] {
            for start in ["", "<pre>", "<script>"] {
                assertLinear("html " + start + part.debugDescription, part.count) { Counted(Array((start + String(repeating: part, count: $0) + end).unicodeScalars)) } scan: { _ = DocumentMarkdownHTML.blocks($0) }
            }
        }
    }

    func testSlowHTMLTakesAboutAsLongAsOrdinary() {
        func work(_ html: String) -> Double {
            let start = clock()
            XCTAssertLessThan(DocumentMarkdownText.withoutRawHTML(text: html, runs: [.init(location: 0, length: html.utf16.count, components: [], inline: DocumentMarkdownText.blockHTMLIntent, link: nil, image: nil, alternate: nil)]).runs.count, 20_000)
            return Double(clock() - start)
        }
        let length = 200_000
        let ordinary = "<p><a href=\"https://example.org\"><b>Some</b></a> words &amp; more</p>\n"
        let expected = work(String(repeating: ordinary, count: length / ordinary.count))
        for (start, part, end) in [("<div>", "<a''", "'>'"), ("<div>", "<a\"'\"", "'>'"), ("<pre>", "\n", "a</pre>"), ("<pre>a", "\n", "</pre>"), ("", "<p>" + String(repeating: "あ", count: 13) + "</p>", "")] {
            XCTAssertLessThan(work(start + String(repeating: part, count: length / part.count) + end), expected * 50, start + part.debugDescription)
        }
    }

    func testTablePatternDoesNotStepBack() {
        let text = String(repeating: " ", count: 2000) + "x"
        func callbacks(_ pattern: NSRegularExpression) -> Int {
            var count = 0
            pattern.enumerateMatches(in: text, options: .reportProgress, range: Former.all(text)) { match, _, _ in count += match == nil ? 1 : 0 }
            return count
        }
        XCTAssertLessThan(callbacks(DocumentInlineMarkdownParser.tableSeparator) * 20, callbacks(Former.table))
    }

    func testOnlyLinksThatCannotCloseAreMarked() {
        for (text, marked) in [("[a](b [c](d)", [3]), ("[a](b [c](d", [3, 9]), ("[a](b(c(d(e", [3]), ("[a](b)", []), ("[a](\\)", []), ("[a](b \"c\")", []), ("[a](b \"c)", [3]), ("[a](<b>)", []), ("[a](<b>c", [3]), ("a(b", []), ("[a](\\(\\(\\(\\>b)", []), ("[a](((\\>b)", []), ("[a]((((\\>b)", [3])] as [(String, [Int])] {
            XCTAssertEqual(DocumentMarkdownScanner.unclosedLinks(Array(text.utf16)).reversed(), marked, text)
        }
        XCTAssertEqual(DocumentMarkdownScanner.unclosedLinks(Array(String(repeating: "[a](", count: 1000).utf16)).count, 1000)
    }

    func testChatLinkThatMayStillCloseWaitsWhileTextArrives() throws {
        for (text, arriving, whole) in [("a](tg://user?id=42 b", 0, 1), ("a](tg://user?id=42 b)", 1, 1), ("a](tg://user?id=42 b](tg://user?id=43 c", 0, 2), ("a](tg://user?id=42 b) ](tg://user?id=43 c", 1, 2)] {
            XCTAssertEqual(try XCTUnwrap(DocumentInlineMarkdownParser.parse(data: Data(text.utf8), arriving: true)).entities.count, arriving, text)
            XCTAssertEqual(try XCTUnwrap(DocumentInlineMarkdownParser.parse(data: Data(text.utf8), arriving: false)).entities.count, whole, text)
        }
    }

    func testHTMLBlocksUTF8MatchesUnicodeScalarReferenceOnGeneratedInputs() {
        var random = SeededGenerator(state: 0x51a7_3001)
        let parts = [
            "<p>", "</p>", "<div class='a > b'>", "</div>", "<td>", "<th>", "</td>",
            "<pre>", "</pre>", "<script>", "</script>", "<SCRIPT>", "</STYLE>", "<style>",
            "<blockquote>", "<figcaption>", "<a href=\"https://example.org\">", "</a>",
            "<custom-very-long-element-name>", "</custom-very-long-element-name>",
            "<!-- note -->", "<?pi?>", "<![CDATA[raw]]>", "<!DOCTYPE html>",
            "&amp;", "&nbsp;", "&mdash;", "&AMP;", "&no;", "&#65;", "&#+65;", "&#x42;", "&#0;", "&#99999999999999;", "&#xD800;",
            " ", "\t", "\n", "\r", "\u{0c}", "word", "é", "Привет", "😀", "日本語", "<", "&",
        ]
        for _ in 0 ..< 400 {
            let count = Int.random(in: 1 ... 30, using: &random)
            let html = (0 ..< count).map { _ in parts[Int.random(in: parts.indices, using: &random)] }.joined()
            XCTAssertEqual(DocumentMarkdownHTML.blocks(html), DocumentMarkdownHTML.blocks(Array(html.unicodeScalars)), html.debugDescription)
        }
    }

    func testPreparedSourceHandlesPreflightAndMathWithoutRegressions() throws {
        let plain = "# Title\n\nParagraph without math.\n\n- a\n- b\n"
        let plainLF = try XCTUnwrap(markdownPreparedSource(data: Data(plain.utf8)))
        let plainCRLF = try XCTUnwrap(markdownPreparedSource(data: Data(plain.replacingOccurrences(of: "\n", with: "\r\n").utf8)))
        XCTAssertEqual(plainLF.text, plain)
        XCTAssertEqual(plainCRLF.text, plain)
        XCTAssertTrue(plainLF.formulasByPlaceholder.isEmpty)

        let utf16LE = Data([0xff, 0xfe]) + Data("Hi\r\nOk".utf16.flatMap { [UInt8($0 & 0xff), UInt8($0 >> 8)] })
        XCTAssertEqual(markdownPreparedSource(data: utf16LE)?.text, "\u{feff}Hi\nOk")

        let kept = try XCTUnwrap(markdownPreparedSource(data: Data("`\r\r\n$x$\n$y$".utf8)))
        XCTAssertEqual(kept.text, "`\r\n$x$\nTGMDMATH0TGMD")

        let combiningFence = " \u{0301}```\n" + String(repeating: ">", count: 65) + "x"
        XCTAssertNil(markdownPreparedSource(data: Data(combiningFence.utf8)))
        let realFence = "  ```\n" + String(repeating: ">", count: 65) + "x\n```"
        XCTAssertNotNil(markdownPreparedSource(data: Data(realFence.utf8)))

        XCTAssertNotNil(markdownPreparedSource(data: Data((String(repeating: ">", count: 64) + "ok").utf8)))
        XCTAssertNil(markdownPreparedSource(data: Data((String(repeating: ">", count: 65) + "no").utf8)))
        XCTAssertNotNil(markdownPreparedSource(data: Data((String(repeating: " ", count: 96) + "ok").utf8)))
        XCTAssertNil(markdownPreparedSource(data: Data((String(repeating: " ", count: 97) + "no").utf8)))

        let multiByteAtLimit = String(repeating: "ж", count: 32_768)
        XCTAssertNotNil(markdownPreparedSource(data: Data(multiByteAtLimit.utf8)))
        XCTAssertNil(markdownPreparedSource(data: Data((multiByteAtLimit + "a").utf8)))

        let voidTags = String(repeating: "<BR><img src=\"x\"><source><hr/>", count: 40) + "<div>ok</div>"
        XCTAssertNotNil(markdownPreparedSource(data: Data(voidTags.utf8)))
        XCTAssertNotNil(markdownPreparedSource(data: Data(String(repeating: "<div>", count: 64).utf8)))
        XCTAssertNil(markdownPreparedSource(data: Data(String(repeating: "<div>", count: 65).utf8)))

        let mixed = "Plain\n$a^2 + b^2$ and \\(x + 1\\)\n```\n$ignored$\n```\n$$\n\\sum x\n$$\n"
        let prepared = try XCTUnwrap(markdownPreparedSource(data: Data(mixed.utf8)))
        XCTAssertEqual(prepared.formulasByPlaceholder.count, 3)
        XCTAssertTrue(prepared.text.contains("$ignored$"))
    }

    private func assertLinear<Element>(_ name: String, _ partLength: Int, make: (Int) -> Counted<Element>, scan: (Counted<Element>) -> Void, line: UInt = #line) {
        let counts = [500, 1000, 2000].map { count -> Int in
            let input = make(count)
            scan(input)
            return input.reads.count
        }
        XCTAssertLessThan(counts[2], 2000 * partLength * 12 + 60_000, name, line: line)
        XCTAssertLessThan(Double(counts[2] - counts[1]), 2.2 * Double(counts[1] - counts[0]) + 600, name, line: line)
    }
}

private struct SeededGenerator: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var value = (state ^ (state >> 30)) &* 0xBF58_476D_1CE4_E5B9
        value = (value ^ (value >> 27)) &* 0x94D0_49BB_1331_11EB
        return value ^ (value >> 31)
    }
}

private struct Counted<Element>: RandomAccessCollection {
    final class Reads { var count = 0 }
    let elements: [Element]
    let reads = Reads()
    init(_ elements: [Element]) { self.elements = elements }
    var startIndex: Int { 0 }
    var endIndex: Int { elements.count }
    subscript(index: Int) -> Element {
        reads.count += 1
        return elements[index]
    }
}

private enum Former {
    static let tag = try! NSRegularExpression(pattern: #"</?([A-Za-z][A-Za-z0-9:-]*)\b[^>]*?>"#)
    static let table = try! NSRegularExpression(pattern: #"^\s*\|?\s*:?-{3,}:?\s*(\|\s*:?-{3,}:?\s*)+\|?\s*$"#)
    static let parenthesis = try! NSRegularExpression(pattern: #"(?<!\\)\\\(.+?\\\)"#)
    static let dollar = try! NSRegularExpression(pattern: #"(?<![\\$])\$(?=\S)[^$]*?(?:\\[A-Za-z]+|[\^_{}])[^$]*?(?<=\S)\$(?!\$)"#)

    static func all(_ text: String) -> NSRange { NSRange(location: 0, length: text.utf16.count) }

    static func ranges(_ pattern: NSRegularExpression, _ text: String) -> [NSRange] {
        pattern.matches(in: text, range: all(text)).flatMap { match in (0 ..< match.numberOfRanges).map(match.range(at:)) }
    }

    static func hasFormula(_ text: String) -> Bool { !ranges(parenthesis, text).isEmpty || !ranges(dollar, text).isEmpty }

    static func tagEnd(_ scalars: [Unicode.Scalar], from start: Int) -> Int? {
        var position = start
        while let mark = scalars[position...].firstIndex(where: { $0 == ">" || $0 == "\"" || $0 == "'" }) {
            if scalars[mark] == ">" { return mark + 1 }
            guard let end = scalars[(mark + 1)...].firstIndex(of: scalars[mark]) else { return scalars[mark...].firstIndex(of: ">").map { $0 + 1 } }
            position = end + 1
        }
        return nil
    }

    static func accepts(_ latex: String) -> Bool {
        !latex.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && latex.utf16.count <= 256
    }

    static func accepted(_ match: DocumentMarkdownBlockFormulas<[String]>.Match) -> [String]? {
        let latex = match.latex.trimmingCharacters(in: .whitespacesAndNewlines)
        return latex.isEmpty || latex.utf16.count > 4096 ? nil : [match.indentation, latex, match.ending, String(match.nextLine)]
    }

    static func lines(_ text: String) -> [String] {
        var lines = text.components(separatedBy: "\n").map { $0 + "\n" }
        let last = String(lines.removeLast().dropLast())
        return last.isEmpty ? lines : lines + [last]
    }

    static func block(_ lines: [String], at start: Int) -> DocumentMarkdownBlockFormulas<[String]>.Match? {
        let (content, ending) = DocumentMarkdownScanner.content(of: lines[start])
        let indentation = String(content.prefix { $0 == " " || $0 == "\t" })
        let text = content.drop { $0 == " " || $0 == "\t" }
        guard text.hasPrefix("$$") || text.hasPrefix("\\[") else { return nil }
        let mark = text.hasPrefix("$$") ? "$$" : "\\]"
        let opening = String(text.dropFirst(2))
        var latex = ""
        for line in start ..< lines.count {
            let (body, end) = line == start ? (opening, ending) : DocumentMarkdownScanner.content(of: lines[line])
            if let close = firstUnescaped(mark, in: body, from: body.startIndex) {
                guard body[close.upperBound...].trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
                return (indentation, latex + body[..<close.lowerBound], end, line + 1)
            }
            latex += body + end
        }
        return nil
    }

    static func replacingFormulas(in text: String, accept: (String) -> String?) -> String {
        var result = ""
        var index = text.startIndex
        var code: Int?
        while index < text.endIndex {
            let next = text.index(after: index)
            if text[index] == "`" {
                let end = text[index...].firstIndex { $0 != "`" } ?? text.endIndex
                let length = text.distance(from: index, to: end)
                result += text[index ..< end]
                (code, index) = (code == length ? nil : length, end)
                continue
            }
            if code == nil, next < text.endIndex, !isEscaped(text, at: index) {
                if text[index] == "\\", text[next] == "(", let close = firstUnescaped("\\)", in: text, from: text.index(after: next)),
                   let replacement = accept(String(text[text.index(after: next) ..< close.lowerBound])) {
                    result += replacement
                    index = close.upperBound
                    continue
                }
                if text[index] == "$", text[next] != "$", !text[next].isWhitespace, let close = firstUnescaped("$", in: text, from: next),
                   !text[text.index(before: close.lowerBound)].isWhitespace,
                   ![text[next], text[close.upperBound...].first ?? " "].allSatisfy(("0" ... "9").contains),
                   let replacement = accept(String(text[next ..< close.lowerBound])) {
                    result += replacement
                    index = close.upperBound
                    continue
                }
            }
            result.append(text[index])
            index = next
        }
        return result
    }

    private static func firstUnescaped(_ mark: String, in text: String, from start: String.Index) -> Range<String.Index>? {
        var start = start
        while let range = text.range(of: mark, range: start ..< text.endIndex) {
            if !isEscaped(text, at: range.lowerBound) { return range }
            start = range.upperBound
        }
        return nil
    }

    private static func isEscaped(_ text: String, at index: String.Index) -> Bool {
        text[..<index].reversed().prefix { $0 == "\\" }.count % 2 == 1
    }
}
