import XCTest
import AppKit
@testable import DocumentXPC
@testable import DocumentServer

final class DocumentSanitizedTextTests: XCTestCase {
    func testStrictRTFStripsUnsafeLinksAndKeepsFormatting() throws {
        let format = try XCTUnwrap(DocumentTextFormat(rawValue: 5))
        for link in ["https://example.org/a", "http://example.org", "tg://resolve?domain=test", "file:///etc/passwd", "javascript:alert(1)", "data:text/plain,a", "relative.txt", "mailto:a@example.org"] {
            let source = NSAttributedString(string: "bold link", attributes: [.font: NSFont.boldSystemFont(ofSize: 14), .link: link])
            let data = try source.data(from: NSRange(location: 0, length: source.length), documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf])
            let value = try XCTUnwrap(DocumentParser.importText(data: data, format: format))
            XCTAssertEqual(value.text, source.string)
            XCTAssertTrue(value.runs.allSatisfy { $0.bold && $0.attachment == nil })
            let expected = ["http", "https", "tg"].contains(URL(string: link)?.scheme ?? "") ? link : nil
            XCTAssertEqual(value.runs.first?.link, expected)
        }
    }

    func testStrictRTFDNeverExportsAttachments() throws {
        let format = try XCTUnwrap(DocumentTextFormat(rawValue: 6))
        let source = NSMutableAttributedString(string: "before ")
        let wrapper = FileWrapper(regularFileWithContents: Data("<svg/>".utf8))
        wrapper.preferredFilename = "diagram.svg"
        source.append(NSAttributedString(attachment: NSTextAttachment(fileWrapper: wrapper)))
        source.append(NSAttributedString(string: " after"))
        let data = try source.data(from: NSRange(location: 0, length: source.length), documentAttributes: [.documentType: NSAttributedString.DocumentType.rtfd])
        let value = try XCTUnwrap(DocumentParser.importText(data: data, format: format))
        XCTAssertTrue(value.runs.allSatisfy { $0.attachment == nil })
        XCTAssertFalse(value.text.contains("\u{fffc}"))
        XCTAssertTrue(value.text.contains("before"))
        XCTAssertTrue(value.text.contains("after"))
    }

    func testStrictInputBudgetRejectsBeforeParsing() throws {
        let format = try XCTUnwrap(DocumentTextFormat(rawValue: 5))
        XCTAssertNil(DocumentParser.importText(data: Data(repeating: 65, count: 2_097_153), format: format))
    }

    func testHostValidationRejectsAttachmentsAndUnsafeSchemes() {
        for link in ["file:///tmp/a", "javascript:alert(1)", "data:text/plain,a", "mailto:a@b", "relative", " https://example.org", "https://", "https://example.org/\n"] {
            let value = DocumentAttributedText(text: "x", runs: [.init(location: 0, length: 1, link: link)])
            XCTAssertFalse(value.isSanitized, link)
        }
        XCTAssertFalse(DocumentAttributedText(text: "\u{fffc}", runs: [.init(location: 0, length: 1, attachment: .init(data: Data(), filename: "a"))]).isSanitized)
        XCTAssertFalse(DocumentAttributedText(text: String(repeating: "a", count: 400_001), runs: []).isSanitized)
        XCTAssertTrue(DocumentAttributedText(text: "hello", runs: []).isSanitized)
    }

    @available(macOS 12.0, *)
    func testStrictMarkdownDropsImageAttributesAndUnsafeLinks() throws {
        let source = "# Title\n\n**bold** [safe](https://example.org) [unsafe](file:///etc/passwd) ![image](data:image/svg+xml;base64,PHN2Zy8+)"
        let value = try XCTUnwrap(DocumentParser.importMarkdown(data: Data(source.utf8), sanitized: true))
        XCTAssertTrue(value.isSanitized)
        XCTAssertTrue(value.runs.allSatisfy { $0.image == nil })
        XCTAssertEqual(value.runs.compactMap(\.link), ["https://example.org"])
        let decoded = try XCTUnwrap(DocumentWire.decode(DocumentMarkdownText.self, data: DocumentWire.encode(value)))
        XCTAssertTrue(decoded.isSanitized)
        let string = try XCTUnwrap(decoded.makeAttributedString(baseURL: URL(fileURLWithPath: "/tmp")))
        string.enumerateAttributes(in: NSRange(location: 0, length: string.length)) { attributes, _, _ in
            XCTAssertNil(attributes[.attachment])
            XCTAssertNil(attributes[NSAttributedString.Key("NSImageURL")])
        }
    }
}
