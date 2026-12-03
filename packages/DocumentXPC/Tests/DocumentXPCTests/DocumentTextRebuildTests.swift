import XCTest
import AppKit
@testable import DocumentXPC

final class DocumentTextRebuildTests: XCTestCase {
    func testIndependentAdjacentRunsPreserveEverySupportedAttribute() throws {
        let value = DocumentAttributedText(text: "bold italic linked", runs: [
            .init(location: 0, length: 5, fontName: "Helvetica", fontSize: 15, bold: true, foreground: [0.1, 0.2, 0.3, 1], alignment: NSTextAlignment.center.rawValue),
            .init(location: 5, length: 7, fontName: "Helvetica", fontSize: 11, italic: true, underline: 1, background: [0.7, 0.6, 0.5, 0.4], alignment: NSTextAlignment.right.rawValue),
            .init(location: 12, length: 6, strikethrough: 2, link: "https://telegram.org/")
        ])
        let rebuilt = try XCTUnwrap(value.makeAttributedString())
        XCTAssertEqual(rebuilt.string, value.text)
        let first = rebuilt.attributes(at: 0, effectiveRange: nil)
        XCTAssertTrue(try XCTUnwrap(first[.font] as? NSFont).fontDescriptor.symbolicTraits.contains(.bold))
        XCTAssertEqual((first[.font] as? NSFont)?.pointSize, 15)
        XCTAssertEqual(first[.foregroundColor] as? NSColor, NSColor(deviceRed: 0.1, green: 0.2, blue: 0.3, alpha: 1))
        XCTAssertEqual((first[.paragraphStyle] as? NSParagraphStyle)?.alignment, .center)
        let second = rebuilt.attributes(at: 5, effectiveRange: nil)
        XCTAssertTrue(try XCTUnwrap(second[.font] as? NSFont).fontDescriptor.symbolicTraits.contains(.italic))
        XCTAssertEqual(second[.underlineStyle] as? Int, 1)
        XCTAssertEqual(second[.backgroundColor] as? NSColor, NSColor(deviceRed: 0.7, green: 0.6, blue: 0.5, alpha: 0.4))
        XCTAssertEqual((second[.paragraphStyle] as? NSParagraphStyle)?.alignment, .right)
        XCTAssertNil(second[.foregroundColor])
        let third = rebuilt.attributes(at: 12, effectiveRange: nil)
        XCTAssertEqual(third[.strikethroughStyle] as? Int, 2)
        XCTAssertEqual(third[.link] as? String, "https://telegram.org/")
        XCTAssertNil(third[.font])
        XCTAssertNil(third[.paragraphStyle])
    }

    func testGapsAndEmptyAttributesRemainUnformatted() throws {
        let value = DocumentAttributedText(text: "a b c d", runs: [
            .init(location: 0, length: 1, underline: 1),
            .init(location: 2, length: 1),
            .init(location: 6, length: 1, link: "tg://resolve?domain=telegram")
        ])
        let rebuilt = try XCTUnwrap(value.makeAttributedString())
        for index in [1, 2, 3, 4, 5] { XCTAssertTrue(rebuilt.attributes(at: index, effectiveRange: nil).isEmpty) }
        XCTAssertEqual(rebuilt.attribute(.underlineStyle, at: 0, effectiveRange: nil) as? Int, 1)
        XCTAssertEqual(rebuilt.attribute(.link, at: 6, effectiveRange: nil) as? String, "tg://resolve?domain=telegram")
        XCTAssertEqual(DocumentAttributedText(text: "", runs: []).makeAttributedString()?.string, "")
    }

    func testAttachmentsKeepOpaqueUploadDataAndIndependentFormatting() throws {
        let bytes = Data([0, 255, 1, 42])
        let value = DocumentAttributedText(text: "a\u{fffc}b", runs: [
            .init(location: 0, length: 1, foreground: [1, 0, 0, 1]),
            .init(location: 1, length: 1, attachment: .init(data: bytes, filename: "opaque.bin")),
            .init(location: 2, length: 1, bold: true)
        ])
        let rebuilt = try XCTUnwrap(value.makeAttributedString())
        let attachment = try XCTUnwrap(rebuilt.attribute(.attachment, at: 1, effectiveRange: nil) as? NSTextAttachment)
        XCTAssertEqual(attachment.fileWrapper?.regularFileContents, bytes)
        XCTAssertEqual(attachment.fileWrapper?.preferredFilename, "opaque.bin")
        XCTAssertNil(attachment.attachmentCell)
        XCTAssertNil(rebuilt.attribute(.foregroundColor, at: 1, effectiveRange: nil))
        XCTAssertNil(rebuilt.attribute(.attachment, at: 2, effectiveRange: nil))
    }

    func testOverlappingRunsRemainRejectedBeforeReconstruction() {
        let value = DocumentAttributedText(text: "abcd", runs: [.init(location: 0, length: 3), .init(location: 2, length: 2, bold: true)])
        XCTAssertFalse(value.isValid)
        XCTAssertNil(value.makeAttributedString())
    }
}
