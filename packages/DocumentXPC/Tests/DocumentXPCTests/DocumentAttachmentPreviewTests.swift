import XCTest
import AppKit
import ImageIO
@testable import DocumentXPC
@testable import DocumentServer

final class DocumentAttachmentPreviewTests: XCTestCase {
    private func pdf() throws -> Data {
        let data = NSMutableData()
        var bounds = CGRect(x: 0, y: 0, width: 120, height: 80)
        let context = try XCTUnwrap(CGContext(consumer: XCTUnwrap(CGDataConsumer(data: data)), mediaBox: &bounds, nil))
        context.beginPDFPage(nil)
        context.setFillColor(CGColor(red: 0.3, green: 0.6, blue: 0.8, alpha: 1))
        context.fill(bounds)
        context.endPDFPage()
        context.closePDF()
        return data as Data
    }

    private func extract(_ bytes: Data, filename: String) throws -> NSTextAttachment {
        let wrapper = FileWrapper(regularFileWithContents: bytes)
        wrapper.preferredFilename = filename
        let attributed = NSAttributedString(attachment: NSTextAttachment(fileWrapper: wrapper))
        let rtfd = try XCTUnwrap(attributed.rtfd(from: NSRange(location: 0, length: attributed.length)))
        let value = try XCTUnwrap(DocumentParser.importText(data: rtfd, format: .rtfd))
        let decoded = try XCTUnwrap(DocumentWire.decode(DocumentAttributedText.self, data: DocumentWire.encode(value)))
        let rebuilt = try XCTUnwrap(decoded.makeAttributedString())
        let attachment = try XCTUnwrap(rebuilt.attribute(.attachment, at: 0, effectiveRange: nil) as? NSTextAttachment)
        XCTAssertNil(attachment.attachmentCell)
        return attachment
    }

    private func pixels(_ image: CGImage) throws -> Data {
        let context = try XCTUnwrap(CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return Data(bytes: try XCTUnwrap(context.data), count: context.bytesPerRow * context.height)
    }

    func testPDFNamedAsBitmapKeepsOriginalUploadAndSeparateSafePreview() throws {
        let bytes = try pdf()
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let mimeTypes = try String(contentsOf: root.appendingPathComponent("Resources/data/mime-types.txt"))
        let names = Set(mimeTypes.components(separatedBy: .newlines).filter { $0.contains(":image/") }.compactMap { $0.split(separator: ":").first.map { "image." + $0 } })
        for name in names.sorted() {
            let attachment = try extract(bytes, filename: name)
            let wrapper = try XCTUnwrap(attachment.fileWrapper)
            XCTAssertEqual(wrapper.filename, name)
            let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathComponent(try XCTUnwrap(wrapper.filename))
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
            try XCTUnwrap(wrapper.regularFileContents).write(to: file)
            XCTAssertEqual(try Data(contentsOf: file), bytes)
            XCTAssertNil(DocumentImagePreview.image(at: file))
            DocumentImagePreview.store(attachment: attachment, at: file)
            let preview = try XCTUnwrap(DocumentImagePreview.stored(at: file))
            let image = try XCTUnwrap(preview.makeImage())
            let expected = try XCTUnwrap(NSImage(data: bytes)?.cgImage(forProposedRect: nil, context: nil, hints: nil))
            XCTAssertEqual(preview.size, CGSize(width: 120, height: 80))
            XCTAssertEqual(image.width, expected.width)
            XCTAssertEqual(image.height, expected.height)
            XCTAssertEqual(try pixels(image), try pixels(expected))
        }
    }

    func testActualPDFAttachmentKeepsUploadBytesAndFilename() throws {
        let bytes = try pdf()
        let wrapper = try XCTUnwrap(extract(bytes, filename: "document.pdf").fileWrapper)
        XCTAssertEqual(wrapper.regularFileContents, bytes)
        XCTAssertEqual(wrapper.filename, "document.pdf")
    }

    func testBitmapAttachmentKeepsExactOriginalBytes() throws {
        let context = try XCTUnwrap(CGContext(data: nil, width: 120, height: 80, bitsPerComponent: 8, bytesPerRow: 480, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let bytes = try XCTUnwrap(NSBitmapImageRep(cgImage: XCTUnwrap(context.makeImage())).representation(using: .png, properties: [:]))
        let wrapper = try XCTUnwrap(extract(bytes, filename: "photo.png").fileWrapper)
        XCTAssertEqual(wrapper.regularFileContents, bytes)
        XCTAssertEqual(wrapper.filename, "photo.png")
    }
}
