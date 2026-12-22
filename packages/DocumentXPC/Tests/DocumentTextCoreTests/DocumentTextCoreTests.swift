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
