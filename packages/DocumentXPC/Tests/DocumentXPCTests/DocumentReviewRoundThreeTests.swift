import XCTest
import AppKit
import PDFKit
@testable import DocumentXPC
@testable import DocumentServer

final class DocumentReviewRoundThreeTests: XCTestCase {
    private let svg = Data("<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"120\" height=\"80\"><rect width=\"120\" height=\"80\" fill=\"red\"/><rect x=\"10\" y=\"20\" width=\"35\" height=\"25\" fill=\"blue\"/></svg>".utf8)

    func testSVGImportMatchesNativeImageAndNeverReturnsVectorRepresentations() throws {
        let original = try XCTUnwrap(NSImage(data: svg))
        let expected = try XCTUnwrap(original.cgImage(forProposedRect: nil, context: nil, hints: nil))
        XCTAssertNil(NSBitmapImageRep(data: svg))
        let result = try XCTUnwrap(DocumentParser.renderPDFNaturalImage(data: svg, page: 0, includeText: false))
        XCTAssertEqual(result.0.imageSize, original.size)
        XCTAssertEqual(result.0.renderedSize, CGSize(width: expected.width, height: expected.height))
        XCTAssertEqual(result.1.width, expected.width)
        XCTAssertEqual(result.1.height, expected.height)
        XCTAssertNil(DocumentParser.renderPDFNaturalImage(data: svg, page: 1, includeText: false))
        XCTAssertNil(DocumentParser.renderPDFNaturalImage(data: svg, page: 0, includeText: true))
    }

    func testRTFDVectorRetainsExactUploadBytesAfterWireAndReconstruction() throws {
        let wrapper = FileWrapper(regularFileWithContents: svg)
        wrapper.preferredFilename = "diagram.svg"
        let attributed = NSAttributedString(attachment: NSTextAttachment(fileWrapper: wrapper))
        let rtfd = try XCTUnwrap(attributed.rtfd(from: NSRange(location: 0, length: attributed.length)))
        let parsed = try XCTUnwrap(DocumentParser.importText(data: rtfd, format: .rtfd))
        let decoded = try XCTUnwrap(DocumentWire.decode(DocumentAttributedText.self, data: DocumentWire.encode(parsed)))
        let rebuilt = try XCTUnwrap(decoded.makeAttributedString())
        let attachment = try XCTUnwrap(rebuilt.attribute(.attachment, at: 0, effectiveRange: nil) as? NSTextAttachment)
        XCTAssertEqual(attachment.fileWrapper?.regularFileContents, svg)
        XCTAssertEqual(attachment.fileWrapper?.filename, "diagram.svg")
        XCTAssertNil(attachment.attachmentCell)
        let preview = try XCTUnwrap(DocumentImagePreview.attachment(attachment))
        XCTAssertEqual(preview.data.count, preview.width * preview.height * 4)
        XCTAssertEqual(preview.size, NSSize(width: 120, height: 80))
        XCTAssertNotNil(preview.makeImage())
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".svg")
        defer { try? FileManager.default.removeItem(at: file) }
        try XCTUnwrap(attachment.fileWrapper?.regularFileContents).write(to: file)
        DocumentImagePreview.store(attachment: attachment, at: file)
        XCTAssertEqual(DocumentImagePreview.stored(at: file)?.size, preview.size)
        let editorImage = try XCTUnwrap(DocumentImagePreview.image(at: file))
        XCTAssertEqual(editorImage.size, preview.size)
        XCTAssertFalse(editorImage.representations.contains { $0 is NSPDFImageRep || $0 is NSEPSImageRep })
        XCTAssertEqual(try Data(contentsOf: file), svg)
        try Data("replaced".utf8).write(to: file)
        XCTAssertNil(DocumentImagePreview.stored(at: file))
    }

    func testNaturalPDFLogicalSizeSurvivesRotationCropAndWire() throws {
        let data = NSMutableData()
        var box = CGRect(x: 0, y: 0, width: 120, height: 80)
        let context = try XCTUnwrap(CGContext(consumer: XCTUnwrap(CGDataConsumer(data: data)), mediaBox: &box, nil))
        context.beginPDFPage(nil)
        context.setFillColor(NSColor.red.cgColor)
        context.fill(box)
        context.endPDFPage()
        context.closePDF()
        for rotation in [0, 90, 180, 270] {
            let document = try XCTUnwrap(PDFDocument(data: data as Data))
            let page = try XCTUnwrap(document.page(at: 0))
            page.rotation = rotation
            page.setBounds(CGRect(x: 10, y: 20, width: 90, height: 50), for: .cropBox)
            let bytes = try XCTUnwrap(document.dataRepresentation())
            let native = try XCTUnwrap(NSImage(data: bytes))
            let result = try XCTUnwrap(DocumentParser.renderPDFNaturalImage(data: bytes, page: 0, includeText: false))
            let metadata = try XCTUnwrap(DocumentWire.decode(DocumentPDFMetadata.self, data: DocumentWire.encode(result.0)))
            XCTAssertEqual(metadata.imageSize, native.size, "rotation \(rotation)")
            XCTAssertEqual(metadata.pageSize, page.bounds(for: .mediaBox).size)
        }
    }

    func testPreviewWireRejectsMalformedPixelsAndTruncation() throws {
        let preview = DocumentImagePreview(data: Data(repeating: 20, count: 24), width: 3, height: 2, size: CGSize(width: 1.5, height: 1))
        let value = DocumentAttributedText(text: "\u{fffc}", runs: [.init(location: 0, length: 1, attachment: .init(data: svg, filename: "diagram.svg", preview: preview))])
        let encoded = try XCTUnwrap(DocumentWire.encode(value))
        for count in 0 ..< encoded.count {
            XCTAssertNil(DocumentWire.decode(DocumentAttributedText.self, data: encoded.prefix(count)))
        }
        XCTAssertNil(DocumentWire.decode(DocumentAttributedText.self, data: encoded + Data([0])))
        let decoded = try XCTUnwrap(DocumentWire.decode(DocumentAttributedText.self, data: (Data([0]) + encoded).dropFirst()))
        XCTAssertEqual(decoded.runs.first?.attachment?.preview?.data, preview.data)
        XCTAssertEqual(decoded.runs.first?.attachment?.data, svg)
        for invalid in [
            DocumentImagePreview(data: preview.data, width: Int.max, height: 2, size: preview.size),
            DocumentImagePreview(data: preview.data.dropLast(), width: 3, height: 2, size: preview.size),
            DocumentImagePreview(data: preview.data, width: 3, height: 2, size: CGSize(width: CGFloat.nan, height: 1))
        ] {
            XCTAssertNil(invalid.makeImage())
            XCTAssertFalse(DocumentTextAttachment(data: svg, filename: "diagram.svg", preview: invalid).isValid)
        }
    }

    func testFilePreviewStoreHonorsByteCountLifetimeAndFileIdentity() throws {
        var now = 1.0
        let store = DocumentPreviewFiles(maximumBytes: 48, maximumCount: 2, lifetime: 10, now: { now })
        let preview = DocumentImagePreview(data: Data(repeating: 20, count: 24), width: 3, height: 2, size: CGSize(width: 3, height: 2))
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let files = (0 ..< 3).map { root.appendingPathComponent("\($0).svg") }
        for file in files {
            try svg.write(to: file)
            store.store(preview, at: file)
            now += 1
        }
        XCTAssertNil(store.get(files[0]))
        XCTAssertNotNil(store.get(files[1]))
        XCTAssertNotNil(store.get(files[2]))
        try Data("replacement".utf8).write(to: files[2])
        XCTAssertNil(store.get(files[2]))
        now = 100
        XCTAssertNil(store.get(files[1]))
        weak var released: DocumentPreviewFiles?
        autoreleasepool {
            let temporary = DocumentPreviewFiles()
            released = temporary
            temporary.store(preview, at: files[0])
        }
        XCTAssertNil(released)
    }

    func testRawPreviewKeepsThumbnailAndMediaDimensionLimits() throws {
        let preview = DocumentImagePreview(data: Data(repeating: 255, count: 400 * 600 * 4), width: 400, height: 600, size: CGSize(width: 400, height: 600))
        let thumbnail = try XCTUnwrap(preview.makeImage(maximumDimension: 320))
        XCTAssertEqual(thumbnail.width, 213)
        XCTAssertEqual(thumbnail.height, 320)
        let media = try XCTUnwrap(preview.makeImage(maximumDimension: 1280))
        XCTAssertEqual(media.width, 400)
        XCTAssertEqual(media.height, 600)
        XCTAssertNil(preview.makeImage(maximumDimension: 0))
    }

    func testUnavailableVectorPreviewDoesNotDiscardOriginalAttachment() throws {
        let bytes = Data("unsupported vector attachment".utf8)
        let wrapper = FileWrapper(regularFileWithContents: bytes)
        wrapper.preferredFilename = "diagram.svg"
        let text = NSAttributedString(attachment: NSTextAttachment(fileWrapper: wrapper))
        let rtfd = try XCTUnwrap(text.rtfd(from: NSRange(location: 0, length: text.length)))
        let result = try XCTUnwrap(DocumentParser.importText(data: rtfd, format: .rtfd))
        XCTAssertEqual(result.runs.first?.attachment?.data, bytes)
        XCTAssertNil(result.runs.first?.attachment?.preview)
    }

    func testEditorRejectsUnregisteredDocumentsAndKeepsBitmapPixels() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("photo.png")
        try svg.write(to: file)
        XCTAssertNil(DocumentImagePreview.image(at: file))
        let bitmap = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 120, pixelsHigh: 80, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 480, bitsPerPixel: 32))
        memset(try XCTUnwrap(bitmap.bitmapData), 255, 480 * 80)
        for format in [NSBitmapImageRep.FileType.png, .jpeg, .tiff] {
            let bytes = try XCTUnwrap(bitmap.representation(using: format, properties: [:]))
            try bytes.write(to: file)
            let native = try XCTUnwrap(NSImage(contentsOf: file))
            let current = try XCTUnwrap(DocumentImagePreview.image(at: file))
            XCTAssertEqual(current.size, native.size)
            XCTAssertEqual(current.cgImage(forProposedRect: nil, context: nil, hints: nil)?.width, 120)
            XCTAssertEqual(current.cgImage(forProposedRect: nil, context: nil, hints: nil)?.height, 80)
        }
    }
}
