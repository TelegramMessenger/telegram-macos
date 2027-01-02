import DocumentRecords
import DocumentTextCore
import XCTest

final class DocumentTextCoreTests: XCTestCase {
    func testTheRichTextAnswerIsReadIntoRuns() throws {
        let source = #"{\rtf1{\fonttbl{\f0\fmodern Courier;}}{\colortbl;\red255;\red0\green0\blue255;}\f0\fs20\qc\b\i\ul\strike\cf1\cb2{\field{\*\fldinst{HYPERLINK "https://t.me/x"}}{\fldrslt a}}}"#
        let value = try XCTUnwrap(DocumentRTFParser.importText(data: Data(source.utf8), sanitized: true))
        XCTAssertEqual(value.text, "a")
        let run = try XCTUnwrap(value.runs.first)
        XCTAssertEqual([run.location, run.length, run.underline, run.strikethrough, run.alignment], [0, 1, 1, 1, 1])
        XCTAssertEqual([run.bold, run.italic, run.monospaced], [true, true, true])
        XCTAssertEqual([run.fontName, run.link], ["Courier", "https://t.me/x"])
        XCTAssertEqual(run.fontSize, 10)
        XCTAssertEqual([run.foreground, run.background], [[1, 0, 0, 1], [0, 0, 1, 1]])
        let large = Data(("{\\rtf1 {\\pict " + String(repeating: "a", count: DocumentTextPolicy.maximumInputBytes) + "}x}").utf8)
        XCTAssertNil(DocumentRTFParser.importText(data: large, sanitized: true))
        XCTAssertEqual(DocumentRTFParser.importText(data: large, sanitized: false)?.text, "x")
    }

    func testTheHTMLAnswerIsReadIntoRuns() throws {
        let source = Data("<b><i><u><s><a href=\"https://example.org/ж\">a</a></s></u></i></b><a href=\"file:///x\">!</a>".utf8)
        let value = try XCTUnwrap(DocumentHTMLParser.importText(data: source, sanitized: true))
        XCTAssertEqual(value.text, "a!")
        let run = try XCTUnwrap(value.runs.first)
        XCTAssertEqual([run.location, run.length, run.underline, run.strikethrough], [0, 1, 1, 1])
        XCTAssertEqual([run.bold, run.italic], [true, true])
        XCTAssertEqual(value.runs.map(\.link), ["https://example.org/ж", nil])
        XCTAssertNil(value.runs.last?.underline)
    }

    func testLockdownRewritesImagesAndHosts() throws {
        let labels = DocumentMarkdownLockdown(imageWithAlt: "{alt} (image from {host})", image: "(image from {host})")
        let sanitized = try XCTUnwrap(DocumentLockdownMarkdown.sanitize("[Example](https://www.example.org) ![Cat](https://images.org/cat.png) ![](https://images.org/a) <img src='https://evil.org'> [Unsafe](file:///tmp/a)", labels: labels))
        XCTAssertEqual(sanitized, "Example (example.org) Cat (image from images.org) (image from images.org)  Unsafe")
        XCTAssertNil(DocumentLockdownMarkdown.sanitize(String(repeating: "![a](https://example.org) ", count: 100), labels: .init(imageWithAlt: String(repeating: "x", count: 4096), image: "")))
        XCTAssertNil(DocumentLockdownMarkdown.sanitize(String(repeating: "<img src='x'>", count: DocumentTextPolicy.maximumRuns + 1), labels: labels))
        XCTAssertEqual(DocumentLockdownMarkdown.sanitize(#"[C](https://a\(b\).example.org/)"#, labels: labels), "C (a(b).example.org)")
        XCTAssertEqual(DocumentLockdownMarkdown.host("https://www.example.org/a"), "example.org")
        XCTAssertEqual(DocumentLockdownMarkdown.host("https://WWW.example.org/a"), "example.org")
        XCTAssertEqual(DocumentLockdownMarkdown.host("HTTP://WwW.Example.Org/a"), "Example.Org")
        XCTAssertEqual(DocumentLockdownMarkdown.host("https://www2.example.org/a"), "www2.example.org")
        XCTAssertEqual(DocumentLockdownMarkdown.sanitize("[Example](https://WWW.example.org/a)", labels: labels), "Example (example.org)")
        XCTAssertEqual(DocumentLockdownMarkdown.sanitize("![Cat](https://WWW.images.org/cat.png) ![](https://WWW.images.org/a) ![Alt](file:///tmp/a) ![](file:///tmp/a)", labels: labels), "Cat (image from images.org) (image from images.org) Alt ")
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

    func testEmptyBrokenAndOversizedHTMLIsRefused() {
        XCTAssertNil(DocumentHTMLParser.importText(data: Data("<p>".utf8) + Data(repeating: 65, count: DocumentTextPolicy.maximumInputBytes), sanitized: true))
        XCTAssertNil(DocumentHTMLParser.importText(data: Data(), sanitized: true))
        XCTAssertNil(DocumentHTMLParser.importText(data: Data([0xff, 0xfe, 0x00]), sanitized: true))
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
