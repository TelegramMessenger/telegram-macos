import XCTest
import AppKit
import CoreText
import PDFKit
@testable import DocumentXPC
@testable import DocumentServer

final class DocumentPDFPreviewTests: XCTestCase {
    private func fixture(colored: Bool = false) throws -> Data {
        try makeTestPDF(width: 403, height: 601, pages: 2) { context, page in
            context.setFillColor(CGColor(gray: 1, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: 403, height: 601))
            if colored {
                context.setFillColor(CGColor(srgbRed: 0.7, green: 0.4, blue: 0.2, alpha: 0.6))
                context.fill(CGRect(x: 10, y: 20, width: 200, height: 300))
                context.setFillColor(CGColor(srgbRed: 0.2, green: 0.4, blue: 0.7, alpha: 0.6))
                context.fillEllipse(in: CGRect(x: 110, y: 170, width: 180, height: 230))
            }
            context.textPosition = CGPoint(x: 20, y: 400)
            CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(string: "Preview page \(page)", attributes: [.font: NSFont.systemFont(ofSize: 16)])), context)
        }
    }

    func testNaturalFormatFractionalSVGAndImageOnlyPreviewParity() throws {
        let colored = try fixture(colored: true)
        let original = try XCTUnwrap(NSImage(data: colored)?.cgImage(forProposedRect: nil, context: nil, hints: nil))
        let actual = try XCTUnwrap(DocumentParser.renderPDFNaturalImage(data: colored, page: 0, includeText: false)?.1)
        XCTAssertEqual(actual.colorSpace, original.colorSpace)
        XCTAssertEqual(actual.bitmapInfo, original.bitmapInfo)
        XCTAssertEqual(actual.bytesPerRow, original.bytesPerRow)
        XCTAssertEqual(try normalizeRGBA(actual), try normalizeRGBA(original))

        for dimensions in ["width=\"13\" height=\"9\"", "width=\"13.2\" height=\"9.7\""] {
            let data = Data("<svg xmlns=\"http://www.w3.org/2000/svg\" \(dimensions)><rect width=\"8.3\" height=\"5.7\" fill=\"#bf6831\" fill-opacity=\"0.4\"/><circle cx=\"8\" cy=\"6\" r=\"3\" fill=\"#369be5\" fill-opacity=\"0.7\"/></svg>".utf8)
            let source = try XCTUnwrap(NSImage(data: data))
            let expected = try XCTUnwrap(source.cgImage(forProposedRect: nil, context: nil, hints: nil))
            let rendered = try XCTUnwrap(DocumentParser.renderPDFNaturalImage(data: data, page: 0, includeText: false))
            XCTAssertEqual(rendered.0.imageSize, source.size)
            XCTAssertEqual([rendered.1.width, rendered.1.height], [expected.width, expected.height])
            XCTAssertEqual(try normalizeRGBA(rendered.1), try normalizeRGBA(expected))
        }

        let data = try fixture()
        for page in 0 ..< 2 {
            let full = try XCTUnwrap(DocumentParser.renderPDFNaturalImage(data: data, page: page))
            let preview = try XCTUnwrap(DocumentParser.renderPDFNaturalImage(data: data, page: page, includeText: false))
            XCTAssertTrue(full.0.text.contains("Preview page \(page)"))
            XCTAssertEqual(preview.0.text, "")
            XCTAssertEqual(preview.0.pageCount, full.0.pageCount)
            XCTAssertEqual(preview.0.pageSize, full.0.pageSize)
            XCTAssertEqual(preview.0.renderedSize, full.0.renderedSize)
            XCTAssertEqual(try normalizeRGBA(preview.1), try normalizeRGBA(full.1))
        }
        XCTAssertNil(DocumentParser.renderPDFNaturalImage(data: data, page: 2, includeText: false))
        XCTAssertNil(DocumentParser.renderPDFNaturalImage(data: Data([0, 255]), page: 0, includeText: false))
    }

    func testRotatedCroppedPagesAndImageOnlyThumbnailPreserveGeometryAndPixels() throws {
        let base = try fixture()
        for rotation in [0, 90, 180, 270] {
            let document = try XCTUnwrap(PDFDocument(data: base))
            for index in 0 ..< document.pageCount {
                let page = try XCTUnwrap(document.page(at: index))
                page.setBounds(CGRect(x: 10, y: 20, width: 403 + index * 100, height: 601 - index * 100), for: .mediaBox)
                page.setBounds(CGRect(x: 25, y: 35, width: 303, height: 401), for: .cropBox)
                page.rotation = rotation
            }
            let data = try XCTUnwrap(document.dataRepresentation())
            for index in 0 ..< document.pageCount {
                let full = try XCTUnwrap(DocumentParser.renderPDFNaturalImage(data: data, page: index))
                let preview = try XCTUnwrap(DocumentParser.renderPDFNaturalImage(data: data, page: index, includeText: false))
                XCTAssertEqual(preview.0.pageSize, full.0.pageSize)
                XCTAssertEqual(preview.0.renderedSize, full.0.renderedSize)
                XCTAssertTrue(preview.0.text.isEmpty)
                XCTAssertTrue(full.0.text.contains("Preview page \(index)"))
                XCTAssertEqual(try normalizeRGBA(preview.1), try normalizeRGBA(full.1))
            }
        }
        func render(_ includeText: Bool) throws -> (DocumentPDFMetadata, Data) {
            let context = try XCTUnwrap(CGContext(data: nil, width: 300, height: 200, bitsPerComponent: 8, bytesPerRow: 1200, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            let metadata = try XCTUnwrap(DocumentParser.renderPDF(data: base, page: 1, width: 300, height: 200, context: context, includeText: includeText))
            return (metadata, try normalizeRGBA(XCTUnwrap(context.makeImage())))
        }
        let full = try render(true), preview = try render(false)
        XCTAssertTrue(full.0.text.contains("Preview page 1"))
        XCTAssertEqual(preview.0.text, "")
        XCTAssertEqual(preview.0.pageSize, full.0.pageSize)
        XCTAssertEqual(preview.1, full.1)
    }
}
