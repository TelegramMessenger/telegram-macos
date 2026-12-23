import XCTest
import AppKit
@testable import DocumentXPC
@testable import DocumentServer

final class DocumentParserParityTests: XCTestCase {
    func testRTFDAttachmentKeepsUploadBytesAndRejectsTraversalAndOverflow() throws {
        let bytes = Data([0, 1, 2, 3, 255])
        let attachment = NSTextAttachment()
        attachment.fileWrapper = FileWrapper(regularFileWithContents: bytes)
        attachment.fileWrapper?.preferredFilename = "payload.bin"
        let source = NSMutableAttributedString(string: "before ")
        source.append(NSAttributedString(attachment: attachment))
        source.append(NSAttributedString(string: " after"))
        let data = try source.data(from: NSRange(location: 0, length: source.length), documentAttributes: [.documentType: NSAttributedString.DocumentType.rtfd])
        let imported = try XCTUnwrap(DocumentParser.importText(data: data, format: .rtfd))
        let rebuilt = try XCTUnwrap(DocumentWire.decode(DocumentAttributedText.self, data: DocumentWire.encode(imported))?.makeAttributedString())
        XCTAssertEqual(rebuilt.string, source.string)
        let restored = try XCTUnwrap(rebuilt.attribute(.attachment, at: 7, effectiveRange: nil) as? NSTextAttachment)
        XCTAssertEqual(restored.fileWrapper?.regularFileContents, bytes)
        XCTAssertEqual(restored.fileWrapper?.filename, "payload.bin")
        XCTAssertNil(restored.attachmentCell)
        let mislabeled = try XCTUnwrap(DocumentParser.importText(data: data, format: .rtf)?.makeAttributedString())
        XCTAssertEqual((mislabeled.attribute(.attachment, at: 7, effectiveRange: nil) as? NSTextAttachment)?.fileWrapper?.regularFileContents, bytes)

        for name in ["../outside.png", "..", ".", "a/b", "a\\b", "a:b", "a\0b"] {
            XCTAssertNil(DocumentAttributedText(text: "\u{fffc}", runs: [.init(location: 0, length: 1, attachment: .init(data: Data([1]), filename: name))]).makeAttributedString())
        }
        let half = DocumentTextAttachment(data: Data(count: DocumentTextAttachment.maximumBytes / 2 + 1), filename: "file.bin")
        XCTAssertNil(DocumentAttributedText(text: "\u{fffc}\u{fffc}", runs: [.init(location: 0, length: 1, attachment: half), .init(location: 1, length: 1, attachment: half)]).makeAttributedString())
        XCTAssertNil(DocumentAttributedText(text: "x", runs: [.init(location: 0, length: 1, attachment: .init(data: Data(), filename: "file.bin"))]).makeAttributedString())
    }

    func testNaturalPDFMatchesAppKit() throws {
        let natural = try makeTestPDF(width: 403, height: 601) { c in
            c.setFillColor(CGColor(gray: 1, alpha: 1)); c.fill(CGRect(x: 0, y: 0, width: 403, height: 601))
            c.setFillColor(CGColor(gray: 0, alpha: 1)); c.fill(CGRect(x: 12, y: 37, width: 43, height: 19))
        }
        let original = try XCTUnwrap(NSImage(data: natural)?.cgImage(forProposedRect: nil, context: nil, hints: nil))
        let (meta, isolated) = try XCTUnwrap(DocumentParser.renderPDFNaturalImage(data: natural, page: 0))
        XCTAssertEqual(meta.renderedSize, CGSize(width: original.width, height: original.height))
        XCTAssertEqual(try normalizeRGBA(isolated), try normalizeRGBA(original))
    }
}
