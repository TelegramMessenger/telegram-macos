import XCTest
import AppKit
import PDFKit
@testable import DocumentXPC
@testable import DocumentServer

final class DocumentParserParityTests: XCTestCase {
    func testRTFDAttachmentKeepsUploadBytesAndFilename() throws {
        let bytes = Data([0, 1, 2, 3, 255])
        let attachment = NSTextAttachment()
        attachment.fileWrapper = FileWrapper(regularFileWithContents: bytes)
        attachment.fileWrapper?.preferredFilename = "payload.bin"
        let source = NSMutableAttributedString(string: "before ")
        source.append(NSAttributedString(attachment: attachment))
        source.append(NSAttributedString(string: " after"))
        let data = try source.data(from: NSRange(location: 0, length: source.length), documentAttributes: [.documentType: NSAttributedString.DocumentType.rtfd])
        let imported = try XCTUnwrap(DocumentParser.importText(data: data, format: .rtfd))
        let reply = try XCTUnwrap(DocumentWire.decode(DocumentAttributedText.self, data: DocumentWire.encode(imported)))
        let rebuilt = try XCTUnwrap(reply.makeAttributedString())
        XCTAssertEqual(rebuilt.string, source.string)
        let restored = try XCTUnwrap(rebuilt.attribute(.attachment, at: 7, effectiveRange: nil) as? NSTextAttachment)
        XCTAssertEqual(restored.fileWrapper?.regularFileContents, bytes)
        XCTAssertEqual(restored.fileWrapper?.filename, "payload.bin")
        XCTAssertEqual(restored.fileWrapper?.preferredFilename, "payload.bin")
        XCTAssertNil(restored.attachmentCell)
        let mislabeled = try XCTUnwrap(DocumentParser.importText(data: data, format: .rtf)?.makeAttributedString())
        XCTAssertEqual((mislabeled.attribute(.attachment, at: 7, effectiveRange: nil) as? NSTextAttachment)?.fileWrapper?.regularFileContents, bytes)
    }

    func testAttachmentRejectsPathsAndAggregateOverflow() {
        for name in ["../outside.png", "..", ".", "a/b", "a\\b", "a:b", "a\0b"] {
            let value = DocumentAttributedText(text: "\u{fffc}", runs: [.init(location: 0, length: 1, attachment: .init(data: Data([1]), filename: name))])
            XCTAssertNil(value.makeAttributedString())
        }
        let attachment = DocumentTextAttachment(data: Data(count: DocumentTextAttachment.maximumBytes / 2 + 1), filename: "file.bin")
        let oversized = DocumentAttributedText(text: "\u{fffc}\u{fffc}", runs: [.init(location: 0, length: 1, attachment: attachment), .init(location: 1, length: 1, attachment: attachment)])
        XCTAssertNil(oversized.makeAttributedString())
        XCTAssertNil(DocumentAttributedText(text: "x", runs: [.init(location: 0, length: 1, attachment: .init(data: Data(), filename: "file.bin"))]).makeAttributedString())
    }

    func testPortraitPDFDoesNotStretchIntoLandscapeSurface() throws {
        let data = NSMutableData()
        let consumer = try XCTUnwrap(CGDataConsumer(data: data))
        var bounds = CGRect(x: 0, y: 0, width: 400, height: 600)
        let context = try XCTUnwrap(CGContext(consumer: consumer, mediaBox: &bounds, nil))
        context.beginPDFPage(nil)
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(bounds)
        context.endPDFPage()
        context.closePDF()
        let bitmap = try XCTUnwrap(CGContext(data: nil, width: 300, height: 200, bitsPerComponent: 8, bytesPerRow: 1200, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let metadata = try XCTUnwrap(DocumentParser.renderPDF(data: data as Data, page: 0, width: 300, height: 200, context: bitmap))
        XCTAssertEqual(metadata.pageSize, bounds.size)
        let pixel = try XCTUnwrap(bitmap.data).assumingMemoryBound(to: UInt8.self)
        XCTAssertEqual(pixel[100 * bitmap.bytesPerRow + 100 * 4 + 3], 255)
        XCTAssertEqual(pixel[100 * bitmap.bytesPerRow + 250 * 4 + 3], 0)
    }

    func testNaturalPDFMatchesUnchangedImageImport() throws {
        let data = NSMutableData()
        let consumer = try XCTUnwrap(CGDataConsumer(data: data))
        var bounds = CGRect(x: 0, y: 0, width: 403, height: 601)
        let context = try XCTUnwrap(CGContext(consumer: consumer, mediaBox: &bounds, nil))
        context.beginPDFPage(nil)
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(bounds)
        context.setFillColor(CGColor(gray: 0, alpha: 1))
        context.fill(CGRect(x: 12, y: 37, width: 43, height: 19))
        context.endPDFPage()
        context.closePDF()
        let original = try XCTUnwrap(NSImage(data: data as Data)?.cgImage(forProposedRect: nil, context: nil, hints: nil))
        let (metadata, isolated) = try XCTUnwrap(DocumentParser.renderPDFNaturalImage(data: data as Data, page: 0))
        XCTAssertEqual(metadata.renderedSize, CGSize(width: original.width, height: original.height))
        XCTAssertEqual(isolated.width, original.width)
        XCTAssertEqual(isolated.height, original.height)
        func pixels(_ image: CGImage) throws -> Data {
            let bitmap = try XCTUnwrap(CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            bitmap.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            return Data(bytes: try XCTUnwrap(bitmap.data), count: bitmap.bytesPerRow * bitmap.height)
        }
        XCTAssertEqual(try pixels(isolated), try pixels(original))
    }

    func testThumbnailPixelsMatchOriginalAcrossPageShapesAndRotation() throws {
        for size in [CGSize(width: 600, height: 200), CGSize(width: 400, height: 600)] {
            for rotation in [0, 90] {
                let data = NSMutableData()
                let consumer = try XCTUnwrap(CGDataConsumer(data: data))
                var bounds = CGRect(origin: .zero, size: size)
                let context = try XCTUnwrap(CGContext(consumer: consumer, mediaBox: &bounds, nil))
                context.beginPDFPage(nil)
                context.setFillColor(CGColor(gray: 1, alpha: 1))
                context.fill(bounds)
                context.setFillColor(CGColor(gray: 0, alpha: 1))
                context.fill(CGRect(x: 12, y: 37, width: 43, height: 19))
                context.endPDFPage()
                context.closePDF()
                let document = try XCTUnwrap(PDFDocument(data: data as Data))
                let page = try XCTUnwrap(document.page(at: 0))
                page.rotation = rotation
                let rotatedData = try XCTUnwrap(document.dataRepresentation())
                let original = try XCTUnwrap(page.thumbnail(of: CGSize(width: 300, height: 200), for: .mediaBox).cgImage(forProposedRect: nil, context: nil, hints: nil))
                let bitmap = try XCTUnwrap(CGContext(data: nil, width: 300, height: 200, bitsPerComponent: 8, bytesPerRow: 1200, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
                let metadata = try XCTUnwrap(DocumentParser.renderPDF(data: rotatedData, page: 0, width: 300, height: 200, context: bitmap))
                let actual = try XCTUnwrap(bitmap.makeImage()?.cropping(to: CGRect(origin: .zero, size: metadata.renderedSize)))
                XCTAssertEqual(actual.width, original.width)
                XCTAssertEqual(actual.height, original.height)
                func pixels(_ image: CGImage) throws -> Data {
                    let normalized = try XCTUnwrap(CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
                    normalized.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
                    return Data(bytes: try XCTUnwrap(normalized.data), count: normalized.bytesPerRow * normalized.height)
                }
                XCTAssertEqual(try pixels(actual), try pixels(original), "\(size), rotation \(rotation)")
            }
        }
    }
}
