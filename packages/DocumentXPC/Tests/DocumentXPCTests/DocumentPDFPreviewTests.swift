import XCTest
import AppKit
import CoreText
import PDFKit
@testable import DocumentXPC
@testable import DocumentServer

final class DocumentPDFPreviewTests: XCTestCase {
    private func fixture(colored: Bool = false) throws -> Data {
        let data = NSMutableData()
        let consumer = try XCTUnwrap(CGDataConsumer(data: data))
        var bounds = CGRect(x: 0, y: 0, width: 403, height: 601)
        let context = try XCTUnwrap(CGContext(consumer: consumer, mediaBox: &bounds, nil))
        for page in 0 ..< 2 {
            context.beginPDFPage(nil)
            context.setFillColor(CGColor(gray: 1, alpha: 1))
            context.fill(bounds)
            if colored {
                context.setFillColor(CGColor(srgbRed: 0.7, green: 0.4, blue: 0.2, alpha: 0.6))
                context.fill(CGRect(x: 10, y: 20, width: 200, height: 300))
                context.setFillColor(CGColor(srgbRed: 0.2, green: 0.4, blue: 0.7, alpha: 0.6))
                context.fillEllipse(in: CGRect(x: 110, y: 170, width: 180, height: 230))
            }
            context.textPosition = CGPoint(x: 20, y: 400)
            CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(string: "Preview page \(page)", attributes: [.font: NSFont.systemFont(ofSize: 16)])), context)
            context.endPDFPage()
        }
        context.closePDF()
        return data as Data
    }

    private func pixels(_ image: CGImage) throws -> Data {
        let context = try XCTUnwrap(CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return Data(bytes: try XCTUnwrap(context.data), count: context.bytesPerRow * context.height)
    }

    func testNativeNaturalImageKeepsNativeRasterFormatBeforeTransport() throws {
        let data = try fixture(colored: true)
        let original = try XCTUnwrap(NSImage(data: data)?.cgImage(forProposedRect: nil, context: nil, hints: nil))
        let actual = try XCTUnwrap(DocumentParser.renderPDFNaturalImage(data: data, page: 0, includeText: false)?.1)
        XCTAssertEqual(actual.colorSpace, original.colorSpace)
        XCTAssertEqual(actual.bitmapInfo, original.bitmapInfo)
        XCTAssertEqual(actual.bytesPerRow, original.bytesPerRow)
        XCTAssertEqual(try pixels(actual), try pixels(original))
    }

    func testNaturalTransportPreservesNativeColorsAndTransparentPixels() throws {
        for data in [try fixture(colored: true), Data("<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"13.2\" height=\"9.7\"><rect width=\"8.3\" height=\"5.7\" fill=\"#bf6831\" fill-opacity=\"0.4\"/></svg>".utf8)] {
            let original = try XCTUnwrap(NSImage(data: data)?.cgImage(forProposedRect: nil, context: nil, hints: nil))
            var target: CGContext?
            let result = DocumentParser.renderPDFNatural(data: data, page: 0, includeText: false, makeContext: { width, height in
                target = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: (width * 4 + 63) & ~63, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
                return target
            })
            XCTAssertNotNil(result)
            let context = try XCTUnwrap(target)
            let image = try XCTUnwrap(context.makeImage())
            XCTAssertEqual(try pixels(image), try pixels(original))
            let storage = try XCTUnwrap(context.data).assumingMemoryBound(to: UInt8.self)
            for row in 0 ..< context.height {
                for column in context.width * 4 ..< context.bytesPerRow { XCTAssertEqual(storage[row * context.bytesPerRow + column], 0) }
            }
        }
    }

    func testReceivedPDFPreviewFitsUnchangedParserCPUCost() throws {
        let data = try fixture()
        var baseline: [UInt64] = []
        var isolated: [UInt64] = []
        for index in 0 ..< 34 {
            for current in index % 2 == 0 ? [false, true] : [true, false] {
                let elapsed: UInt64 = autoreleasepool {
                    let start = DispatchTime.now().uptimeNanoseconds
                    let image: CGImage?
                    if current { image = DocumentParser.renderReceivedPDFPreviewImage(data: data)?.1 }
                    else { image = NSImage(data: data)?.cgImage(forProposedRect: nil, context: nil, hints: nil) }
                    let elapsed = DispatchTime.now().uptimeNanoseconds - start
                    XCTAssertNotNil(image)
                    return elapsed
                }
                if index >= 4 {
                    if current { isolated.append(elapsed) } else { baseline.append(elapsed) }
                }
            }
        }
        baseline.sort(); isolated.sort()
        let ratio = Double(isolated[15]) / Double(baseline[15])
        print("Received PDF preview CPU only: baseline median ns=\(baseline[15]), isolated median ns=\(isolated[15]), ratio=\(ratio); excludes IPC and transport")
        XCTAssertLessThanOrEqual(ratio, 1.10)
    }

    func testDirectNaturalRenderingMatchesNativePixelsWithOneTarget() throws {
        let originalData = try fixture(colored: true)
        for rotation in [0, 90, 180, 270] {
            let document = try XCTUnwrap(PDFDocument(data: originalData))
            for index in 0 ..< document.pageCount {
                let page = try XCTUnwrap(document.page(at: index))
                page.rotation = rotation
                page.setBounds(CGRect(x: 25, y: 35, width: 303.4, height: 401.6), for: .cropBox)
            }
            let data = try XCTUnwrap(document.dataRepresentation())
            for index in 0 ..< document.pageCount {
                let source = try XCTUnwrap(NSImage(data: data))
                let representation = try XCTUnwrap(source.representations.first as? NSPDFImageRep)
                representation.currentPage = index
                if index != 0 { source.size = representation.size }
                let expected = try XCTUnwrap(source.cgImage(forProposedRect: nil, context: nil, hints: nil))
                var target: CGContext?
                var allocations = 0
                let metadata = try XCTUnwrap(DocumentParser.renderPDFNatural(data: data, page: index, includeText: false, makeContext: { width, height in
                    allocations += 1
                    target = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
                    return target
                }))
                XCTAssertEqual(allocations, 1)
                XCTAssertEqual(metadata.imageSize, source.size)
                XCTAssertEqual(metadata.pageSize, document.page(at: index)?.bounds(for: .mediaBox).size)
                XCTAssertEqual(try pixels(XCTUnwrap(target?.makeImage())), try pixels(expected), "rotation \(rotation), page \(index)")
            }
        }
    }

    func testDirectNaturalRenderingPreservesColoredTransparentFractionalSVG() throws {
        for dimensions in ["width=\"13\" height=\"9\"", "width=\"13.2\" height=\"9.7\""] {
            let data = Data("<svg xmlns=\"http://www.w3.org/2000/svg\" \(dimensions)><rect width=\"8.3\" height=\"5.7\" fill=\"#bf6831\" fill-opacity=\"0.4\"/><circle cx=\"8\" cy=\"6\" r=\"3\" fill=\"#369be5\" fill-opacity=\"0.7\"/></svg>".utf8)
            let source = try XCTUnwrap(NSImage(data: data))
            let expected = try XCTUnwrap(source.cgImage(forProposedRect: nil, context: nil, hints: nil))
            let actual = try XCTUnwrap(DocumentParser.renderPDFNaturalImage(data: data, page: 0, includeText: false))
            XCTAssertEqual(actual.0.imageSize, source.size)
            XCTAssertEqual(actual.1.width, expected.width)
            XCTAssertEqual(actual.1.height, expected.height)
            XCTAssertEqual(try pixels(actual.1), try pixels(expected))
        }
    }

    func testNaturalSurfacePreservesTransparentVectorPixelsAndPadding() throws {
        guard DocumentLimits.makeSurface(width: 13, height: 9) != nil else { throw XCTSkip("IOSurface allocation unavailable") }
        let data = Data("<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"13\" height=\"9\"><rect width=\"8\" height=\"5\" fill=\"red\" fill-opacity=\"0.4\"/></svg>".utf8)
        let original = try XCTUnwrap(NSImage(data: data)?.cgImage(forProposedRect: nil, context: nil, hints: nil))
        let rendered = try XCTUnwrap(DocumentParser.renderPDFNatural(data: data, page: 0, includeText: false))
        let image = try XCTUnwrap(DocumentLimits.image(rendered.1))
        XCTAssertEqual(try pixels(original), try pixels(image))
        let surface = rendered.1
        let bytes = surface.baseAddress.assumingMemoryBound(to: UInt8.self)
        for row in 0 ..< surface.height {
            for column in surface.width * 4 ..< surface.bytesPerRow {
                XCTAssertEqual(bytes[row * surface.bytesPerRow + column], 0)
            }
        }
        for offset in surface.height * surface.bytesPerRow ..< surface.allocationSize { XCTAssertEqual(bytes[offset], 0) }
    }

    func testImageOnlyNaturalPreviewPreservesPixelsPageAndSize() throws {
        let data = try fixture()
        for page in 0 ..< 2 {
            let full = try XCTUnwrap(DocumentParser.renderPDFNaturalImage(data: data, page: page))
            let preview = try XCTUnwrap(DocumentParser.renderPDFNaturalImage(data: data, page: page, includeText: false))
            XCTAssertTrue(full.0.text.contains("Preview page \(page)"))
            XCTAssertEqual(preview.0.text, "")
            XCTAssertEqual(preview.0.pageCount, full.0.pageCount)
            XCTAssertEqual(preview.0.pageSize, full.0.pageSize)
            XCTAssertEqual(preview.0.renderedSize, full.0.renderedSize)
            XCTAssertEqual(try pixels(preview.1), try pixels(full.1))
        }
        XCTAssertNil(DocumentParser.renderPDFNaturalImage(data: data, page: 2, includeText: false))
        XCTAssertNil(DocumentParser.renderPDFNaturalImage(data: Data([0, 255]), page: 0, includeText: false))
    }

    func testImageOnlyNaturalPreviewPreservesMediaBoxForRotatedCroppedPages() throws {
        for rotation in [0, 90, 180, 270] {
            let document = try XCTUnwrap(PDFDocument(data: fixture()))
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
                XCTAssertEqual(preview.0.pageSize, full.0.pageSize, "page \(index), rotation \(rotation)")
                XCTAssertEqual(preview.0.renderedSize, full.0.renderedSize)
                XCTAssertEqual(preview.0.pageCount, document.pageCount)
                XCTAssertTrue(preview.0.text.isEmpty)
                XCTAssertTrue(full.0.text.contains("Preview page \(index)"))
                XCTAssertEqual(try pixels(preview.1), try pixels(full.1))
            }
        }
    }

    func testImageOnlyThumbnailPreservesPixelsAndDefaultTextExtraction() throws {
        let data = try fixture()
        func render(_ includeText: Bool) throws -> (DocumentPDFMetadata, Data) {
            let context = try XCTUnwrap(CGContext(data: nil, width: 300, height: 200, bitsPerComponent: 8, bytesPerRow: 1200, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            let metadata = try XCTUnwrap(DocumentParser.renderPDF(data: data, page: 1, width: 300, height: 200, context: context, includeText: includeText))
            return (metadata, try pixels(XCTUnwrap(context.makeImage())))
        }
        let full = try render(true)
        let preview = try render(false)
        XCTAssertTrue(full.0.text.contains("Preview page 1"))
        XCTAssertEqual(preview.0.text, "")
        XCTAssertEqual(preview.0.pageCount, full.0.pageCount)
        XCTAssertEqual(preview.0.pageSize, full.0.pageSize)
        XCTAssertEqual(preview.0.renderedSize, full.0.renderedSize)
        XCTAssertEqual(preview.1, full.1)
    }
}
