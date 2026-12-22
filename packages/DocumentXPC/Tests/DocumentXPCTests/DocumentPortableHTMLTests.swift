import AppKit
import XCTest
@testable import DocumentServer
@testable import DocumentTextCore
@testable import DocumentXPC

final class DocumentPortableHTMLTests: XCTestCase {
    func testMacHTMLImportStillUsesAppKit() throws {
        let data = Data("<p>Hello 😀 Привет</p>".utf8)
        let original = try? NSAttributedString(data: data, options: [.documentType: NSAttributedString.DocumentType.html, .characterEncoding: String.Encoding.utf8.rawValue], documentAttributes: nil)
        try XCTSkipIf(original == nil, "Original AppKit HTML importer unavailable in execution sandbox")
        let apple = try XCTUnwrap(DocumentParser.importText(data: data, format: .html))
        XCTAssertTrue(apple.text.contains("😀 Привет"))
        XCTAssertTrue(apple.runs.contains { $0.fontName != nil || $0.fontSize != nil })
        let portable = try XCTUnwrap(DocumentHTMLParser.importText(data: data, sanitized: false))
        XCTAssertTrue(portable.text.contains("😀 Привет"))
        XCTAssertTrue(portable.runs.allSatisfy { $0.fontName == nil && $0.fontSize == nil })
    }

    func testMacSanitizedHTMLStillStripsAttachments() throws {
        let data = Data("<p>Keep</p><img src=\"https://example.org/x.png\">".utf8)
        let format = try XCTUnwrap(DocumentTextFormat(rawValue: 7))
        let apple = DocumentParser.importText(data: data, format: format)
        if let apple {
            XCTAssertTrue(apple.isSanitized)
            XCTAssertTrue(apple.runs.allSatisfy { $0.attachment == nil })
            XCTAssertFalse(apple.text.contains("\u{fffc}"))
        }
        let portable = try XCTUnwrap(DocumentHTMLParser.importText(data: data, sanitized: true))
        XCTAssertTrue(portable.isSanitized)
        XCTAssertTrue(portable.text.contains("Keep"))
        XCTAssertTrue(portable.runs.allSatisfy { $0.attachment == nil })
    }
}
