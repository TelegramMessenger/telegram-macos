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
        XCTAssertEqual(DocumentLockdownMarkdown.host("https://WWW.example.org/a"), "example.org")
        XCTAssertEqual(DocumentLockdownMarkdown.host("HTTP://WwW.Example.Org/a"), "Example.Org")
        XCTAssertEqual(DocumentLockdownMarkdown.host("https://www2.example.org/a"), "www2.example.org")
        XCTAssertEqual(DocumentLockdownMarkdown.sanitize("[Example](https://WWW.example.org/a)", labels: labels), "Example (example.org)")
        XCTAssertEqual(DocumentLockdownMarkdown.sanitize("![Cat](https://WWW.images.org/cat.png) ![](https://WWW.images.org/a) ![Alt](file:///tmp/a) ![](file:///tmp/a)", labels: labels), "Cat (image from images.org) (image from images.org) Alt ")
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

    func testInlineEntitiesCountUTF16Units() throws {
        let source = "👋🏽 é e\u{301} **жирный 😀** `漢字` ~~𝒳~~ ||да||\n> цитата 🇺🇦\n# Глава 😀\n```swift\nlet п = \"👨‍👩‍👧\"\n```\nдалі [сайт 😀](https://example.org/ї)"
        let value = try XCTUnwrap(DocumentInlineMarkdownParser.parse(data: Data(source.utf8), arriving: false))
        XCTAssertEqual(value.text, "👋🏽 é e\u{301} жирный 😀 漢字 𝒳 да\nцитата 🇺🇦\nГлава 😀\nlet п = \"👨‍👩‍👧\"\nдалі сайт 😀")
        let units = Array(value.text.utf16)
        XCTAssertEqual(value.entities.map { String(decoding: units[$0.range], as: UTF16.self) }, ["жирный 😀", "漢字", "𝒳", "да", "цитата 🇺🇦", "Глава 😀", "let п = \"👨‍👩‍👧\"", "сайт 😀"])
        XCTAssertEqual(value.entities.map(\.type), [.Bold, .Code, .Strikethrough, .Spoiler, .BlockQuote(isCollapsed: false), .Bold, .Pre(language: "swift"), .TextUrl(url: "https://example.org/ї")])
        for encoding in [String.Encoding.utf16LittleEndian, .utf16BigEndian] {
            let mark: [UInt8] = encoding == .utf16LittleEndian ? [0xff, 0xfe] : [0xfe, 0xff]
            let same = try XCTUnwrap(DocumentInlineMarkdownParser.parse(data: Data(mark) + XCTUnwrap(source.data(using: encoding)), arriving: false))
            XCTAssertEqual(same.text, value.text)
            XCTAssertEqual(same.entities.map(\.range), value.entities.map(\.range))
        }
    }

    func testInlineMarkdownLimitCountsUTF16Units() {
        for (unit, count) in [("a", 400_000), ("й", 400_000), ("漢", 400_000), ("😀", 200_000)] {
            let atLimit = String(repeating: unit, count: count)
            XCTAssertEqual(DocumentInlineMarkdownParser.parse(data: Data(atLimit.utf8), arriving: false)?.text, atLimit)
            XCTAssertNil(DocumentInlineMarkdownParser.parse(data: Data((atLimit + "a").utf8), arriving: false), unit)
        }
        XCTAssertNil(DocumentInlineMarkdownParser.parse(data: Data(("**" + String(repeating: "a", count: 399_997) + "**").utf8), arriving: false))
    }

    func testAnArrivingLinkStaysPlainUntilItEnds() throws {
        for (source, count) in [("😀 [да](tg://user?id=42", 0), ("😀 tg://user?id=42", 0), ("😀 tg://user?id=42 да", 1), ("😀 [да](tg://user?id=42 да", 0), ("😀 [да](tg://user?id=42 да)", 1)] {
            XCTAssertEqual(try XCTUnwrap(DocumentInlineMarkdownParser.parse(data: Data(source.utf8), arriving: true)).entities.count, count, source)
        }
    }

    func testAddressesInCodeMarksAreLinks() throws {
        for (source, kinds) in [
            ("`https://example.org/ї`", [.TextUrl(url: "https://example.org/%D1%97")]), ("`http`", [.Code]), ("`http://example.org b`", [.Code]), ("`example.org`", [.Code]), ("`їжак`", [.Code]),
        ] as [(String, [DocumentInlineMarkdown.Entity.Kind])] {
            XCTAssertEqual(try XCTUnwrap(DocumentInlineMarkdownParser.parse(data: Data(source.utf8), arriving: false)).entities.map(\.type), kinds, source)
        }
    }

    func testLinkDestinationsEndAtSeparatorsOfAnyLength() throws {
        for (character, isSeparator) in [("\u{85}", true), ("\u{a0}", true), ("\u{2028}", true), ("\u{3000}", true), ("\u{e0001}", true), ("ї", false), ("漢", false), ("😀", false)] {
            let source = "[a](https://example.org/\(character)b)"
            let value = try XCTUnwrap(DocumentInlineMarkdownParser.parse(data: Data(source.utf8), arriving: false))
            XCTAssertEqual(value.text, isSeparator ? source : "a", source.debugDescription)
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
            ("<u>a<s style=\"text-decoration:none\">b</s></u><u style=\"text-decoration-line: none\">c</u>", ["ab:u", "c:"]),
            ("<s>a<span style=\"text-decoration: underline\">b</span></s><span style=\"text-decoration: underline line-through red\">c</span>", ["a:s", "b:us", "c:us"]),
            ("<b style=\"mso-bidi-font-weight:normal;font-weight\">a</b><b style=\"font-weight:heavy\">b</b>", ["a:b", "b:b"]),
            ("<p style=\"font: bold 12px Arial\">a</p><p style=\"font: italic 600 12px/1.5 'Segoe UI',sans-serif\">b</p><p style=\"font: 500 small serif\">c</p>", ["a:b", "b:bi", "c:"]),
            ("<b>a<i style=\"font: 12px / 2 Arial\">b</i><i style=\"font: inherit\">c</i></b>", ["a:b", "b:", "c:b"]),
            ("<b style=\"font: 12px\">a</b><b style=\"font: bold bold 12px Arial\">b</b><b style=\"font: 12 Arial\">c</b>", ["a:b", "b:b", "c:b"]),
            ("<p style=\"font-weight: bold; font: 12px Arial\">a</p><p style=\"font: 12px Arial; font-weight: bold\">b</p>", ["a:", "b:b"]),
            ("<p style=\"font: bold 12px Arial !important; font-weight: normal\">a</p>", ["a:b"]),
        ] {
            XCTAssertEqual(try styles(html), expected, html)
        }
    }

    func testWhiteSpaceStylesKeepSpacesAndLines() throws {
        let code = "<meta charset='utf-8'><div style=\"color: #ccc;white-space: pre;\"><div>func a() {</div><div><span>    return</span><span>  1</span></div><br><div>}</div></div>"
        XCTAssertEqual(try text(code), "func a() {\n    return  1\n\n}\n")
        for (html, expected) in [
            ("<p style=\"white-space: PRE-WRAP\">a  b\n\tc</p>", "a  b\n\tc\n"),
            ("<p style=\"white-space: pre-line\">a\nb</p>", "a\nb\n"),
            ("<span style=\"white-space-collapse: preserve;\">a  b</span>", "a  b"),
            ("<div style=\"white-space: pre\">a  <b>b  </b><i style=\"white-space: normal\">c  d</i>  e</div>", "a  b  c d  e\n"),
            ("<div style=\"white-space: pre\"><p style=\"white-space: nowrap\">a  b</p><p>c  d</p></div>e  f", "a b\nc  d\ne f"),
            ("<pre style=\"white-space: normal\">a  b\nc</pre>", "a b c\n"),
            ("<p style=\"white-space: pre; white-space: wrong\">a  b</p>", "a  b\n"),
            ("<p style=\"white-space: normal; white-space: pre !important; white-space: normal\">a  b</p>", "a  b\n"),
            ("x <span style=\"white-space: pre\"> a </span> y", "x  a  y"),
            ("a <span style=\"white-space: pre\">\nb </span>", "a\nb"),
            ("<pre>\r\na\r\n\rb</pre>", "a\n\nb\n"),
            ("<div style=\"white-space: pre\"><div>a</div>\n<div>b</div>\n\n<div>c</div></div>", "a\nb\n\nc\n"),
            ("a<pre>\n</pre>b", "a\n\nb"),
            ("<pre>&#10;a</pre>", "a\n"),
            ("<pre>&#10;\na</pre>", "\na\n"),
            ("<pre><br>a</pre>", "\na\n"),
            ("<pre>a ", "a "),
            ("<div>x<span style=\"white-space: pre\">a  ", "xa  "),
            ("<span style=\"white-space: pre\">a </span>", "a"),
            ("<p style=\"white-space:/*;*/pre\">a  b</p>", "a  b\n"),
            ("<table style=\"white-space: pre\">\n<tr>\n<td>a  b</td>\n<td>c</td>\n</tr>\n</table>", "a  b\tc\n"),
        ] {
            XCTAssertEqual(try text(html), expected, html)
        }
    }

    func testHiddenElementsStayOutOfTheText() throws {
        for (html, expected) in [
            ("a<div style=\"display:none\">s<p style=\"display:block\">s</p></div>b", "ab"),
            ("a <span hidden>s<br>s &amp; s</span> b", "a b"),
            ("<div>x<span style=\"DISPLAY: None !important\">s</div>y", "x\ny"),
            ("<div style=\"display:none\"><p>s</div>b", "b"),
            ("a<br hidden>b<hr style=\"display:none\">c", "abc"),
            ("<p>a<p hidden>s<p>b</p>", "a\nb\n"),
            ("<ul><li>a<li style=\"display:none\">s<li>b</ul>", "a\nb\n"),
            ("<table><tr><td>a<td style=\"display:none\">s<td>b</table>", "a\tb\n"),
            ("<a style=\"color:red\" href=\"https://example.org\" hidden>s</a>b", "b"),
            ("<div hidden style=\"display:block\">a</div><p hidden=\"until-found\">b</p>", "a\nb\n"),
            ("<p data-hidden aria-hidden=\"true\" title=\"hidden\">a</p><p style=\"display:none;display:block\">b</p>", "a\nb\n"),
            ("<p style=\"visibility:hidden\">a</p>", "a\n"),
            ("a<p hidden><b>s<p>b</p>c", "a\nb\nc"),
            ("<ul><li hidden><i>s<li>b</ul>c", "b\nc"),
            ("<a hidden><b>s<a>b</a>c", "bc"),
            ("<div hidden><p><b>s<p>s</div>c", "c"),
            ("a<span style=\"display:none;display:invalid\">s</span>b", "ab"),
            ("a<span hidden style=\"display:invalid\">s</span>b", "ab"),
            ("a<span style=\"display:/**/none\">s</span>b", "ab"),
            ("a<span style=\"/*;*/display:none/* ! */\">s</span>b", "ab"),
            ("a<span style=\"/*/ display:block; */display:none\">s</span>b", "ab"),
            ("a<span style=\"background:url(/*x);display:none\">s</span>b", "ab"),
            ("a<span style=\"font-family:'/*';display:none\">s</span>b", "ab"),
            ("a<span style=\"color:red/*;display:none\">b</span>", "ab"),
            ("a<span style='font-family:\"a;display:none;b\"'>x</span>b", "axb"),
            ("a<span style='font-family:\"a\\\";display:none;b\"'>x</span>b", "axb"),
            ("a<span style='background:url(a;display:none;b)'>x</span>b", "axb"),
            ("a<span style='background:url(\"a);display:none;b\")'>x</span>b", "axb"),
            ("a<span style='color:{;display:none;}'>x</span>b", "axb"),
            ("a<span style='display:none;background:url(a;display:block;b)'>s</span>b", "ab"),
            ("a<span style='content:\"/*\";display:none'>s</span>b", "ab"),
            ("a<span style='display:n\\6fne'>s</span>b", "ab"),
            ("a<span style='display:none;display:table-bogus'>s</span>b", "ab"),
            ("a<span style='display:none;display:flex grid'>s</span>b", "ab"),
            ("a<span style='display:none;display:inline block'>s</span>b", "ab"),
            ("a<span style='display:none;display:inline flex'>x</span>b", "axb"),
            ("a<span style='display:none;display:inline-table'>x</span>b", "axb"),
            ("a<ul><li hidden><menu><li>s</li></menu></li></ul>b", "a\nb"),
            ("a<ul><li hidden><dir><li>s</li></dir></li></ul>b", "a\nb"),
            ("<table><tr><td>a<td hidden><b>s<tr><td>b</table>c", "a\nb\nc"),
            ("<table><tr hidden><td>s<td>s<tr><td>b</table>c", "b\nc"),
            ("<table hidden><tr><td>s</table>c", "c"),
            ("<p><b hidden><b hidden><b hidden><b hidden>s</p></b></b></b>b", "b"),
            ("<p style=white-space:pre hidden>s<p>a  b", "a b"),
            ("<table><tr style=white-space:pre><td hidden>s<td>a  b<tr><td>c  d</table>e  f", "a  b\nc d\ne f"),
        ] {
            XCTAssertEqual(try text(html), expected, html)
        }
    }

    func testClosedElementsTakeTheirLinkAndStyleWithThem() throws {
        for (html, expected) in [
            ("<a hidden href=https://x.org><b>s<a>y</a>z", "y:b z:b"),
            ("<a hidden href=https://x.org><b>s<a href=https://y.org>y</a>z", "y:by z:b"),
            ("<a hidden href=https://x.org>s<li>s<a href=https://y.org>y</a></li>z", "y:y z:"),
            ("<a href=https://x.org>a<p hidden>s<p>b</a>c", "a:x b:x c:"),
            ("<p hidden><a href=https://x.org><b>s<p>a</a>b</b>c", "a:bx b:b c:"),
            ("<b>a<p hidden>s<b>s<p>b</b></b>c", "a:b b:b c:"),
            ("a<select><option hidden><b>s<option>y</select>z", "a: z:b"),
            ("<dl><dt hidden><i>s<dd>a</dl>b", "a:i b:i"),
            ("<table><tr><td hidden><a href=https://x.org><b>s<tr><td>b</table>c", "b: c:"),
            ("<table><tr hidden><td><a href=https://x.org>s<tr><td>b</table>c", "b: c:"),
            ("<table><tbody hidden><tr><td><a href=https://x.org>s<tbody><tr><td>b</table>c", "b: c:"),
            ("<table hidden><tr><td><a href=https://x.org>s</table>c", "c:"),
            ("<a href=https://x.org>a<table><tr><td>b</table>c</a>d", "a:x b:x c:x d:"),
            ("<div style=white-space:pre;font-weight:bold hidden>s<b>s</div>a  b", "a:b b:b"),
            ("<p style=white-space:pre;font-weight:bold hidden>s<p>a  b", "a: b:"),
        ] {
            let value = try XCTUnwrap(DocumentHTMLParser.importText(data: Data(html.utf8), sanitized: true), html)
            let units = Array(value.text.utf16)
            let letters = value.runs.flatMap { run -> [String] in
                let marks = (run.bold ? "b" : "") + (run.italic ? "i" : "") + (run.link.map { String($0.dropFirst(8).prefix(1)) } ?? "")
                return String(decoding: units[run.location ..< run.location + run.length], as: UTF16.self).filter(\.isLetter).map { "\($0):\(marks)" }
            }
            XCTAssertEqual(letters.joined(separator: " "), expected, html)
        }
    }

    func testQuotesInsideUnquotedAttributesAreOrdinary() throws {
        for (html, expected) in [
            ("<p title=it's>a</p><p>b</p>", "a\nb\n"),
            ("<p title=5\">a</p><p x'y \"z>b</p>", "a\nb\n"),
            ("<p title = \"a>b\">a</p><p title='\">'>b</p>", "a\nb\n"),
            ("<br title=it's>a</p x=it's>b", "a\nb"),
        ] {
            XCTAssertEqual(try text(html), expected, html)
        }
        let link = try XCTUnwrap(DocumentHTMLParser.importText(data: Data("<a title=it's href=https://example.org>site</a>".utf8), sanitized: true))
        XCTAssertEqual(link.runs.map(\.link), ["https://example.org"])
    }

    func testLongStyledMarkupKeepsItsText() throws {
        let deep = String(repeating: "<div style=\"white-space:pre\">", count: 60) + String(repeating: " \n", count: 30_000) + "a"
        XCTAssertEqual(try text(deep).utf8.count, 60_001)
        let styled = String(repeating: "<b style=\"font:italic 12px a;white-space:pre\">a </b>", count: 3_900)
        XCTAssertEqual(try text(styled).utf8.count, 7_799)
        XCTAssertEqual(try text("<div hidden>" + String(repeating: "a \n&amp;", count: 100_000) + "</div>b"), "b")
        XCTAssertEqual(try text("<a " + String(repeating: "x='", count: 200_000) + ">b"), "b")
    }

    func testUnclosedFormattingIsKeptWithoutNestingDeeper() throws {
        for unclosed in ["<div><b>x</div>", "<p><b>x</p>", "<p><font color=red>x", "<li><i><u>x</li>", "<table><tr><td><b>x</table>"] {
            XCTAssertEqual(try text(String(repeating: unclosed, count: 200)).filter { $0 == "x" }.count, 200, unclosed)
        }
        XCTAssertEqual(try text((1 ... 200).map { "<p><font style=\"font-weight:\($0)\">x</p>" }.joined()).filter { $0 == "x" }.count, 200)
        let font = String(repeating: "<b style='font:" + String(repeating: "normal ", count: 1_000) + "'>", count: 8)
        XCTAssertEqual(try text("<p>" + font + "x" + String(repeating: "<p>x", count: 3_900)).filter { $0 == "x" }.count, 3_901)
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

    private func text(_ html: String) throws -> String {
        try XCTUnwrap(DocumentHTMLParser.importText(data: Data(html.utf8), sanitized: true), html).text
    }

    func testCharacterReferencesFollowTheHTMLStandard() throws {
        for (html, expected) in [
            ("&laquo;Привет&raquo;&nbsp;&mdash; caf&eacute;&hellip; 5&nbsp;&euro; &rarr; &hearts;", "«Привет»\u{a0}— café… 5\u{a0}€ → ♥"),
            ("&#8212;&#x2014;&#X1f600;", "——😀"),
            ("&#147;Word&#148; &#150; it&#146;s&#133; &#x80;", "“Word” – it’s… €"),
            ("&#0; &#xD800; &#1114112; &#99999999999999999999;", "\u{fffd} \u{fffd} \u{fffd} \u{fffd}"),
            ("&copy 2026, Q&ampA, &#8364 5, &lt;b&gt;", "© 2026, Q&A, € 5, <b>"),
            ("R&D &unknown; &ltimes; &mdash &Mdash; &#; &#x; &#xyz; &", "R&D &unknown; &ltimes; &mdash &Mdash; &#; &#x; &#xyz; &"),
        ] {
            XCTAssertEqual(try text("<p>\(html)</p>"), expected + "\n")
        }
        let link = try XCTUnwrap(DocumentHTMLParser.importText(data: Data("<a href=\"https://example.org/?a=1&amp;b=2&copy=3&reg4&lt;\">x</a>".utf8), sanitized: false))
        XCTAssertEqual(link.runs.compactMap(\.link), ["https://example.org/?a=1&b=2&copy=3&reg4<"])
    }

    func testWordMarkupDoesNotLeakOrSwallowText() throws {
        XCTAssertEqual(try text("<html xmlns:o=\"urn:schemas-microsoft-com:office:office\"><head><!--[if gte mso 9]><xml></xml><![endif]--></head><body><!--StartFragment--><p class=MsoListParagraph><![if !supportLists]><span>1.</span><![endif]>First<o:p></o:p></p><p>Second</p><!--EndFragment--></body></html>"), "1.First\nSecond\n")
        XCTAssertEqual(try text("<?xml:namespace prefix = o ns = \"urn:schemas-microsoft-com:office:office\" /><p>Kept</p>"), "Kept\n")
        for comment in ["<!-->", "<!--->", "<!---->", "<!-- a > b -->", "<!-- a --!>", "<!-- a ---->", "<!>", "</>", "</ p>", "<!DOCTYPE html>", "<![CDATA[a]]>"] {
            XCTAssertEqual(try text("one\(comment)two"), "onetwo", comment)
            XCTAssertEqual(try text("<head>\(comment)<title>T</title></head>two"), "two", comment)
        }
        XCTAssertEqual(try text("one<!-- open <p>two"), "one")
        XCTAssertEqual(try text("1 <2 <- <3 </"), "1 <2 <- <3 </")
    }

    func testBlankLinesFromLineBreaksAreKept() throws {
        XCTAssertEqual(try text("one<br>two<br><br/>three"), "one\ntwo\n\nthree")
        XCTAssertEqual(try text("<div>one</div><div><br></div><div>two</div>"), "one\n\ntwo\n")
        XCTAssertEqual(try text("<br><p>one<br></p>\n<p>two</p>"), "one\ntwo\n")
        let bold = try XCTUnwrap(DocumentHTMLParser.importText(data: Data("a<br><br><b>b</b>".utf8), sanitized: true)?.runs.first(where: \.bold))
        XCTAssertEqual(bold.location, 3)
    }

    func testLineBreakAddedByCopyingIsNotABlankLine() throws {
        let added = "<br class=\"Apple-interchange-newline\">"
        XCTAssertEqual(try text("<!--StartFragment--><p>one</p><p>two</p><!--EndFragment-->" + added), "one\ntwo\n")
        XCTAssertEqual(try text("<div>one</div><div><br></div>" + added), "one\n\n")
        XCTAssertEqual(try text("<span>one</span>" + added), "one\n")
        XCTAssertEqual(try text("<p>one</p><br class=\"other\">"), "one\n\n")
    }

    func testIndentedMarkupDoesNotIndentTheText() throws {
        for (html, expected) in [
            ("<div>\n  one\n</div>\n<div>\n  two\n</div>\n", "one\ntwo\n"),
            ("one<br>\ntwo<br />\r\n\tthree", "one\ntwo\nthree"),
            ("<ul>\n  <li>\n    <b> one</b>\n  </li>\n  <li> two </li>\n</ul>", "one\ntwo\n"),
            ("<table>\n <tr>\n  <td> a </td>\n  <td> b </td>\n </tr>\n</table>", "a\tb\n"),
            ("<p>one <b> two </b> three</p>", "one two three\n"),
            ("<p>one</p><p>&nbsp;two</p>", "one\n\u{a0}two\n"),
            ("<pre>  one\n  two</pre> three", "  one\n  two\nthree"),
        ] {
            let value = try XCTUnwrap(DocumentHTMLParser.importText(data: Data(html.utf8), sanitized: true))
            XCTAssertEqual(value.text, expected, html)
        }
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

    func testHeadSkipsTheContentsOfItsScriptsStylesAndTitle() throws {
        for hidden in ["<script>if (a<b) { /* don't */ }</script>", "<script>var s = \"<div>x</div>\";</script>", "<script>var s = \"</head>\";</script>", "<style>/* a<b don't */</style>",
                       "<title>a<b don't</title>", "<template><p>x</p></template>", "<noscript><p>x</p></noscript>", "<SCRIPT>\"<body>\"</SCRIPT ><meta charset=utf-8><style>p > a {}</style>"] {
            XCTAssertEqual(try text("<html><head>\(hidden)</head><body><p>Hello</p></body></html>"), "Hello\n", hidden)
            XCTAssertEqual(try text("<html><head>\(hidden)<body>Hello"), "Hello", hidden)
        }
        XCTAssertEqual(try text("<head><script>a</head><body>Hello"), "")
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

    func testHTMLSkippedAttributesAndSinglePassAnchorParsing() throws {
        let skippedA = String(repeating: "a", count: 8191)
        let skippedB = String(repeating: "b", count: 8191)
        let html = Data("<p><a data-a=\"\(skippedA)\" data-b=\"\(skippedB)\" href=\"https://example.org/p?x=1&amp;y=2\" style=\"font-weight:bold;font-style:italic\">ok</a></p>".utf8)
        let parsed = try XCTUnwrap(DocumentHTMLParser.importText(data: html, sanitized: true))
        XCTAssertTrue(parsed.text.contains("ok"))
        let run = try XCTUnwrap(parsed.runs.first { $0.link != nil })
        XCTAssertEqual(run.link, "https://example.org/p?x=1&y=2")
        XCTAssertTrue(run.bold)
        XCTAssertTrue(run.italic)

        let styleFirst = Data("<p><a style=\"text-decoration:underline\" href=\"https://example.org/s\">link</a></p>".utf8)
        let styleFirstParsed = try XCTUnwrap(DocumentHTMLParser.importText(data: styleFirst, sanitized: true))
        let styleFirstRun = try XCTUnwrap(styleFirstParsed.runs.first { $0.link != nil })
        XCTAssertEqual(styleFirstRun.link, "https://example.org/s")
        XCTAssertEqual(styleFirstRun.underline, 1)

        let tooLong = String(repeating: "z", count: 8193)
        let rejectedBefore = Data("<p><a data-huge=\"\(tooLong)\" href=\"https://example.org\" style=\"font-weight:bold\">no</a></p>".utf8)
        let rejectedBeforeParsed = try XCTUnwrap(DocumentHTMLParser.importText(data: rejectedBefore, sanitized: true))
        XCTAssertTrue(rejectedBeforeParsed.runs.allSatisfy { $0.link == nil && !$0.bold })

        let rejectedAfterHref = Data("<p><a href=\"https://example.org\" data-huge=\"\(tooLong)\" style=\"font-weight:bold\">half</a></p>".utf8)
        let rejectedAfterHrefParsed = try XCTUnwrap(DocumentHTMLParser.importText(data: rejectedAfterHref, sanitized: true))
        XCTAssertEqual(rejectedAfterHrefParsed.runs.compactMap(\.link), ["https://example.org"])
        XCTAssertTrue(rejectedAfterHrefParsed.runs.allSatisfy { !$0.bold })

        let rejectedDuplicateHref = Data("<p><a href=\"https://example.org\" href=\"\(tooLong)\" style=\"font-weight:bold\">dup</a></p>".utf8)
        let rejectedDuplicateHrefParsed = try XCTUnwrap(DocumentHTMLParser.importText(data: rejectedDuplicateHref, sanitized: true))
        XCTAssertEqual(rejectedDuplicateHrefParsed.runs.compactMap(\.link), ["https://example.org"])
        XCTAssertTrue(rejectedDuplicateHrefParsed.runs.allSatisfy { !$0.bold })

        let unquotedTooLong = Data("<p><a data-huge=\(tooLong) href=\"https://example.org\">unq</a></p>".utf8)
        let unquotedTooLongParsed = try XCTUnwrap(DocumentHTMLParser.importText(data: unquotedTooLong, sanitized: true))
        XCTAssertTrue(unquotedTooLongParsed.runs.allSatisfy { $0.link == nil })

        let longKey = String(repeating: "k", count: 65)
        let longKeyParsed = try XCTUnwrap(DocumentHTMLParser.importText(data: Data("<p><a \(longKey)=\"x\" href=\"https://example.org\">k</a></p>".utf8), sanitized: true))
        XCTAssertTrue(longKeyParsed.runs.allSatisfy { $0.link == nil })
    }

    func testHTMLClosingTagAttributesHiddenCaseAndEntityFastPath() throws {
        let strayClosing = try XCTUnwrap(DocumentHTMLParser.importText(data: Data("<b>one</span style=\"font-weight:normal\">two</b>".utf8), sanitized: true))
        XCTAssertEqual(strayClosing.text, "onetwo")
        XCTAssertTrue(strayClosing.runs.allSatisfy(\.bold))

        let closing = try XCTUnwrap(DocumentHTMLParser.importText(data: Data("<b>one</b style=\"font-weight:normal\">two</b>".utf8), sanitized: true))
        XCTAssertEqual(closing.text, "onetwo")
        let closingUnits = Array(closing.text.utf16)
        XCTAssertEqual(closing.runs.map { String(decoding: closingUnits[$0.location ..< $0.location + $0.length], as: UTF16.self) + ($0.bold ? ":b" : ":") }, ["one:b", "two:"])

        let closingBold = try XCTUnwrap(DocumentHTMLParser.importText(data: Data("<b>one</b></b style=\"font-weight:bold\">two".utf8), sanitized: true))
        XCTAssertEqual(closingBold.text, "onetwo")
        let closingBoldUnits = Array(closingBold.text.utf16)
        XCTAssertEqual(closingBold.runs.map { String(decoding: closingBoldUnits[$0.location ..< $0.location + $0.length], as: UTF16.self) + ($0.bold ? ":b" : ":") }, ["one:b", "two:"])

        let hidden = try XCTUnwrap(DocumentHTMLParser.importText(data: Data("<p>a</p><SCRIPT>secret</scriptx>still</ScRiPt ><STYLE>body{}</STYLE/><p>b</p>".utf8), sanitized: true))
        XCTAssertTrue(hidden.text.contains("a"))
        XCTAssertTrue(hidden.text.contains("b"))
        XCTAssertFalse(hidden.text.contains("secret"))
        XCTAssertFalse(hidden.text.contains("still"))
        XCTAssertFalse(hidden.text.contains("body"))

        let entities = try XCTUnwrap(DocumentHTMLParser.importText(data: Data("<a href=\"https://plain.example.org/path\">p</a> <a href=\"https://enc.example.org/?a=1&amp;b=&#x32;\">e</a>".utf8), sanitized: true))
        XCTAssertEqual(entities.runs.compactMap(\.link), ["https://plain.example.org/path", "https://enc.example.org/?a=1&b=2"])
    }

    func testLockdownUnescapeAndMaximumRunsBoundary() throws {
        let labels = DocumentMarkdownLockdown(imageWithAlt: "{alt} (image from {host})", image: "(image from {host})")
        for (source, expected) in [
            ("[Plain](https://example.org/path)", "Plain (example.org)"),
            (#"[A](https://example.org/a\(b\)c\\d\ae\))"#, "A (example.org)"),
            (#"[B](https://example.org/a\\\b)"#, "B (example.org)"),
            (#"[C](https://a\(b\).example.org/)"#, "C (a(b).example.org)"),
            (#"[D](https://example.org/trailing\)"#, "D (example.org)"),
            (#"[E](https://example.org/\\(x\\))"#, "E (example.org)"),
        ] {
            XCTAssertEqual(DocumentLockdownMarkdown.sanitize(source, labels: labels), expected, source)
        }

        let unit = "<img src='x'>"
        let atLimit = String(repeating: unit, count: DocumentTextPolicy.maximumRuns)
        XCTAssertEqual(DocumentLockdownMarkdown.sanitize(atLimit, labels: labels), "")
        XCTAssertNil(DocumentLockdownMarkdown.sanitize(atLimit + unit, labels: labels))
        let inCode = "`" + unit + "`"
        XCTAssertEqual(DocumentLockdownMarkdown.sanitize(atLimit + inCode, labels: labels), inCode)
    }

    func testInlineMarkdownWantsPageAndFormulaFastPaths() {
        let largePlain = String(repeating: "plain text line without markdown triggers\n", count: 500)
        XCTAssertFalse(DocumentInlineMarkdownParser.wantsPage(largePlain))

        XCTAssertTrue(DocumentInlineMarkdownParser.wantsPage("# Heading"))
        XCTAssertTrue(DocumentInlineMarkdownParser.wantsPage("###### Heading"))
        XCTAssertFalse(DocumentInlineMarkdownParser.wantsPage("#nospace"))
        XCTAssertFalse(DocumentInlineMarkdownParser.wantsPage("#\tTab"))
        XCTAssertFalse(DocumentInlineMarkdownParser.wantsPage("#  TwoSpaces"))
        XCTAssertFalse(DocumentInlineMarkdownParser.wantsPage("# "))
        XCTAssertFalse(DocumentInlineMarkdownParser.wantsPage("####### TooDeep"))

        XCTAssertFalse(DocumentInlineMarkdownParser.wantsPage("- only one"))
        XCTAssertTrue(DocumentInlineMarkdownParser.wantsPage("- first\n* second"))
        XCTAssertTrue(DocumentInlineMarkdownParser.wantsPage("  + first\n12) second"))
        XCTAssertTrue(DocumentInlineMarkdownParser.wantsPage("1. first\n2. second"))
        XCTAssertFalse(DocumentInlineMarkdownParser.wantsPage("1.nospace\n-  double"))
        XCTAssertFalse(DocumentInlineMarkdownParser.wantsPage("- outside\n```\n- inside\n- inside2\n```"))

        XCTAssertTrue(DocumentInlineMarkdownParser.wantsPage("$$\nx^2\n$$"))
        XCTAssertTrue(DocumentInlineMarkdownParser.wantsPage("  \\[x + 1\\]"))
        XCTAssertTrue(DocumentInlineMarkdownParser.hasInlineFormula("Value $x^2$ here"))
        XCTAssertTrue(DocumentInlineMarkdownParser.hasInlineFormula("Value \\(x + 1\\) here"))
        XCTAssertFalse(DocumentInlineMarkdownParser.hasInlineFormula("Code `$x^2$` and `\\(x + 1\\)` here"))
        XCTAssertFalse(DocumentInlineMarkdownParser.hasInlineFormula("Price is $10 and $20"))
        XCTAssertTrue(DocumentInlineMarkdownParser.hasInlineFormula("Split \\`code`(x\\) here"))

        XCTAssertTrue(DocumentInlineMarkdownParser.wantsPage("a | b\n--- | ---"))
        XCTAssertTrue(DocumentInlineMarkdownParser.wantsPage("| a | b |\n| :--- | ---: |"))
        XCTAssertFalse(DocumentInlineMarkdownParser.wantsPage("no pipe\n--- | ---"))
        XCTAssertFalse(DocumentInlineMarkdownParser.wantsPage("a | b\n-- | --"))
        XCTAssertFalse(DocumentInlineMarkdownParser.wantsPage("```\na | b\n```\n--- | ---"))
        XCTAssertTrue(DocumentInlineMarkdownParser.wantsPage("a | b\n```\nc\n```\n--- | ---"))
    }

    func testInlineMarkdownWantsPageKeepsItsLineBreaks() {
        for (source, expected) in [
            ("Text\n\n# Heading\n", true),
            ("Text\r\n\n# Heading", true),
            ("Text\r\n# Heading", false),
            ("a | b\r\n--- | ---", false),
            ("- one\n- two", true),
            ("- one\r\n- two", false),
            ("a |\u{301} b\n--- | ---", false),
            ("- one\n\u{A0}```\n- two\n ```", false),
            ("Один\n\u{3000}- два\n٣. три", true),
            ("\n# Heading", true),
            ("a | b\n\n--- | ---", false),
            ("a | b\nтекст\n--- | ---", false),
            ("```\n$$x$$\n# Heading\n```", false),
            ("```\n# Heading\n```\n\u{B}# Heading\nтекст $x^2$", true),
            ("\t \u{B}- one\n\u{C}+ two", true),
            (String(repeating: "plain text\n", count: 500) + "$$x$$", true),
            ("", false),
        ] {
            XCTAssertEqual(DocumentInlineMarkdownParser.wantsPage(source), expected, source.debugDescription)
        }
    }
}
