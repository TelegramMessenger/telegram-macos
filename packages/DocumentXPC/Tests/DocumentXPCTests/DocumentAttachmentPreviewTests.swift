import XCTest
import AppKit
import ImageIO
@testable import DocumentXPC
@testable import DocumentServer

final class DocumentAttachmentPreviewTests: XCTestCase {
    private func samplePDF() throws -> Data {
        try makeTestPDF(width: 120, height: 80) { context in
            context.setFillColor(CGColor(red: 0.3, green: 0.6, blue: 0.8, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: 120, height: 80))
        }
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

    func testPDFNamedAsBitmapKeepsOriginalUploadAndSeparateSafePreview() throws {
        let bytes = try samplePDF()
        let mimeTypes = try String(contentsOf: repoRoot.appendingPathComponent("Resources/data/mime-types.txt"))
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
            let preview = try XCTUnwrap((attachment as? DocumentOpaqueAttachment)?.preview)
            let image = try XCTUnwrap(preview.makeImage())
            let expected = try XCTUnwrap(NSImage(data: bytes)?.cgImage(forProposedRect: nil, context: nil, hints: nil))
            XCTAssertEqual(preview.size, CGSize(width: 120, height: 80))
            XCTAssertEqual(image.width, expected.width)
            XCTAssertEqual(image.height, expected.height)
            XCTAssertEqual(try normalizeRGBA(image), try normalizeRGBA(expected))
        }
    }

    func testActualPDFAttachmentKeepsUploadBytesAndFilename() throws {
        let bytes = try samplePDF()
        let wrapper = try XCTUnwrap(extract(bytes, filename: "document.pdf").fileWrapper)
        XCTAssertEqual(wrapper.regularFileContents, bytes)
        XCTAssertEqual(wrapper.filename, "document.pdf")
    }

    func testBitmapAttachmentKeepsExactOriginalBytes() throws {
        let bytes = try XCTUnwrap(NSBitmapImageRep(cgImage: try makeTestImage(width: 120, height: 80)).representation(using: .png, properties: [:]))
        let wrapper = try XCTUnwrap(extract(bytes, filename: "photo.png").fileWrapper)
        XCTAssertEqual(wrapper.regularFileContents, bytes)
        XCTAssertEqual(wrapper.filename, "photo.png")
    }

    func testLargeAttachmentAllowanceDoesNotExpandContactParsing() {
        var data = Data("BEGIN:VCARD\r\nVERSION:3.0\r\nFN:Alice\r\nEND:VCARD\r\n".utf8)
        data.append(Data(repeating: 10, count: 8 * 1024 * 1024))
        XCTAssertNil(DocumentNativeParser.parseContact(data))
    }

    func testTenMiBPDFAttachmentPreservesUploadAndCaption() throws {
        var bytes = try makeTestPDF(width: 100, height: 100)
        bytes.append(Data(repeating: 32, count: 10 * 1024 * 1024 - bytes.count))
        let attachment = NSTextAttachment()
        attachment.fileWrapper = FileWrapper(regularFileWithContents: bytes)
        attachment.fileWrapper?.preferredFilename = "scan.pdf"
        let source = NSMutableAttributedString(string: "caption ")
        source.append(NSAttributedString(attachment: attachment))
        let data = try source.data(from: NSRange(location: 0, length: source.length), documentAttributes: [.documentType: NSAttributedString.DocumentType.rtfd])
        let baseline = try NSAttributedString(data: data, options: [.documentType: NSAttributedString.DocumentType.rtfd], documentAttributes: nil)
        XCTAssertGreaterThan(data.count, 8 * 1024 * 1024)
        for format in [DocumentTextFormat.rtfd, .rtf] {
            let parsed = try XCTUnwrap(DocumentParser.importText(data: data, format: format))
            let decoded = try XCTUnwrap(DocumentWire.decode(DocumentAttributedText.self, data: DocumentWire.encode(parsed)))
            let restored = try XCTUnwrap(decoded.makeAttributedString())
            XCTAssertEqual(restored.string, baseline.string)
            let restoredAttachment = try XCTUnwrap(restored.attribute(.attachment, at: 8, effectiveRange: nil) as? NSTextAttachment)
            let baselineAttachment = try XCTUnwrap(baseline.attribute(.attachment, at: 8, effectiveRange: nil) as? NSTextAttachment)
            XCTAssertEqual(restoredAttachment.fileWrapper?.regularFileContents, baselineAttachment.fileWrapper?.regularFileContents)
            XCTAssertEqual(restoredAttachment.fileWrapper?.filename, "scan.pdf")
            XCTAssertNil(restoredAttachment.attachmentCell)
        }
    }

    func testSVGAttachmentsPreviewWireBoundsAndRawDimensionLimits() throws {
        let svg = Data("<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"120\" height=\"80\"><rect width=\"120\" height=\"80\" fill=\"red\"/><rect x=\"10\" y=\"20\" width=\"35\" height=\"25\" fill=\"blue\"/></svg>".utf8)
        let original = try XCTUnwrap(NSImage(data: svg))
        let expected = try XCTUnwrap(original.cgImage(forProposedRect: nil, context: nil, hints: nil))
        XCTAssertNil(NSBitmapImageRep(data: svg))
        let natural = try XCTUnwrap(DocumentParser.renderPDFNaturalImage(data: svg, page: 0, includeText: false))
        XCTAssertEqual(natural.0.imageSize, original.size)
        XCTAssertEqual(natural.1.width, expected.width)
        XCTAssertEqual(natural.1.height, expected.height)
        XCTAssertNil(DocumentParser.renderPDFNaturalImage(data: svg, page: 1, includeText: false))
        XCTAssertNil(DocumentParser.renderPDFNaturalImage(data: svg, page: 0, includeText: true))

        let attachment = try extract(svg, filename: "diagram.svg")
        XCTAssertEqual(attachment.fileWrapper?.regularFileContents, svg)
        XCTAssertEqual(attachment.fileWrapper?.filename, "diagram.svg")
        let svgPreview = try XCTUnwrap((attachment as? DocumentOpaqueAttachment)?.preview)
        XCTAssertEqual(svgPreview.size, NSSize(width: 120, height: 80))
        XCTAssertNotNil(svgPreview.makeImage())

        let unrenderable = Data("unsupported vector attachment".utf8)
        let kept = try extract(unrenderable, filename: "diagram.svg")
        XCTAssertEqual(kept.fileWrapper?.regularFileContents, unrenderable)
        XCTAssertNil((kept as? DocumentOpaqueAttachment)?.preview)

        let preview = DocumentImagePreview(data: Data(repeating: 20, count: 24), width: 3, height: 2, size: CGSize(width: 1.5, height: 1))
        let encoded = try XCTUnwrap(DocumentWire.encode(DocumentAttributedText(text: "\u{fffc}", runs: [.init(location: 0, length: 1, attachment: .init(data: svg, filename: "diagram.svg", preview: preview))])))
        for count in 0 ..< encoded.count { XCTAssertNil(DocumentWire.decode(DocumentAttributedText.self, data: encoded.prefix(count))) }
        XCTAssertNil(DocumentWire.decode(DocumentAttributedText.self, data: encoded + Data([0])))
        let decoded = try XCTUnwrap(DocumentWire.decode(DocumentAttributedText.self, data: (Data([0]) + encoded).dropFirst()))
        XCTAssertEqual(decoded.runs.first?.attachment?.preview?.data, preview.data)
        for invalid in [
            DocumentImagePreview(data: preview.data, width: Int.max, height: 2, size: preview.size),
            DocumentImagePreview(data: preview.data.dropLast(), width: 3, height: 2, size: preview.size),
            DocumentImagePreview(data: preview.data, width: 3, height: 2, size: CGSize(width: CGFloat.nan, height: 1))
        ] {
            XCTAssertNil(invalid.makeImage())
            XCTAssertFalse(DocumentTextAttachment(data: svg, filename: "diagram.svg", preview: invalid).isValid)
        }

        let tall = DocumentImagePreview(data: Data(repeating: 255, count: 400 * 600 * 4), width: 400, height: 600, size: CGSize(width: 400, height: 600))
        XCTAssertEqual(tall.makeImage(maximumDimension: 320)?.width, 213)
        XCTAssertEqual(tall.makeImage(maximumDimension: 320)?.height, 320)
        XCTAssertEqual(tall.makeImage(maximumDimension: 1280)?.width, 400)
        XCTAssertNil(tall.makeImage(maximumDimension: 0))
    }
}
