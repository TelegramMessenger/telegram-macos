import XCTest
import AppKit
import PDFKit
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

    func testPDFGeometryNaturalImportAndRotatedThumbnailParity() throws {
        let portrait = try makeTestPDF(width: 400, height: 600) { $0.setFillColor(CGColor(gray: 1, alpha: 1)); $0.fill(CGRect(x: 0, y: 0, width: 400, height: 600)) }
        let landscape = try XCTUnwrap(CGContext(data: nil, width: 300, height: 200, bitsPerComponent: 8, bytesPerRow: 1200, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        XCTAssertEqual(try XCTUnwrap(DocumentParser.renderPDF(data: portrait, page: 0, width: 300, height: 200, context: landscape)).pageSize, CGSize(width: 400, height: 600))
        let pixel = try XCTUnwrap(landscape.makeImage()?.dataProvider?.data) as Data
        XCTAssertEqual(pixel[100 * landscape.bytesPerRow + 100 * 4 + 3], 255)
        XCTAssertEqual(pixel[100 * landscape.bytesPerRow + 250 * 4 + 3], 0)

        let natural = try makeTestPDF(width: 403, height: 601) { c in
            c.setFillColor(CGColor(gray: 1, alpha: 1)); c.fill(CGRect(x: 0, y: 0, width: 403, height: 601))
            c.setFillColor(CGColor(gray: 0, alpha: 1)); c.fill(CGRect(x: 12, y: 37, width: 43, height: 19))
        }
        let original = try XCTUnwrap(NSImage(data: natural)?.cgImage(forProposedRect: nil, context: nil, hints: nil))
        let (meta, isolated) = try XCTUnwrap(DocumentParser.renderPDFNaturalImage(data: natural, page: 0))
        XCTAssertEqual(meta.renderedSize, CGSize(width: original.width, height: original.height))
        XCTAssertEqual(try normalizeRGBA(isolated), try normalizeRGBA(original))

        for size in [CGSize(width: 600, height: 200), CGSize(width: 400, height: 600)] {
            for rotation in [0, 90] {
                let data = try makeTestPDF(width: size.width, height: size.height) { c in
                    c.setFillColor(CGColor(gray: 1, alpha: 1)); c.fill(CGRect(origin: .zero, size: size))
                    c.setFillColor(CGColor(gray: 0, alpha: 1)); c.fill(CGRect(x: 12, y: 37, width: 43, height: 19))
                }
                let document = try XCTUnwrap(PDFDocument(data: data))
                let page = try XCTUnwrap(document.page(at: 0))
                page.rotation = rotation
                let expected = try XCTUnwrap(page.thumbnail(of: CGSize(width: 300, height: 200), for: .mediaBox).cgImage(forProposedRect: nil, context: nil, hints: nil))
                let bitmap = try XCTUnwrap(CGContext(data: nil, width: 300, height: 200, bitsPerComponent: 8, bytesPerRow: 1200, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
                let m = try XCTUnwrap(DocumentParser.renderPDF(data: try XCTUnwrap(document.dataRepresentation()), page: 0, width: 300, height: 200, context: bitmap))
                let actual = try XCTUnwrap(bitmap.makeImage()?.cropping(to: CGRect(origin: .zero, size: m.renderedSize)))
                XCTAssertEqual([actual.width, actual.height], [expected.width, expected.height])
                XCTAssertEqual(try normalizeRGBA(actual), try normalizeRGBA(expected), "\(size), rotation \(rotation)")
            }
        }
    }
}
