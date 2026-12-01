import AppKit
import ImageIO
import XCTest

struct PixelDimensions: Equatable {
    let width: Int32
    let height: Int32
}

private enum MarkdownResolvedImageSource {
    case remote(String)
    case data(Data, PixelDimensions)
    case unsupported
}

__LIMITS__
__RESOLVER__

final class MarkdownImageTests: XCTestCase {
    private func pdf() throws -> Data {
        let data = NSMutableData()
        var box = CGRect(x: 0, y: 0, width: 100, height: 200)
        let consumer = try XCTUnwrap(CGDataConsumer(data: data))
        let context = try XCTUnwrap(CGContext(consumer: consumer, mediaBox: &box, nil))
        context.beginPDFPage(nil)
        context.fill(box)
        context.endPDFPage()
        context.closePDF()
        return data as Data
    }

    private func bitmap(_ type: NSBitmapImageRep.FileType, width: Int = 40, height: Int = 20) throws -> Data {
        let context = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let image = try XCTUnwrap(context.makeImage())
        return try XCTUnwrap(NSBitmapImageRep(cgImage: image).representation(using: type, properties: [:]))
    }

    private func resolve(_ data: Data, mime: String = "image/png") -> MarkdownResolvedImageSource {
        return markdownResolveImageSource("data:\(mime);base64,\(data.base64EncodedString())", limits: MarkdownSafetyLimits())
    }

    private func assertUnsupported(_ source: MarkdownResolvedImageSource, file: StaticString = #filePath, line: UInt = #line) {
        guard case .unsupported = source else { return XCTFail("Document bytes entered the inline raster resource path", file: file, line: line) }
    }

    func testPDFDisguisedAsPNGIsRejectedBeforeInlineStorage() throws {
        assertUnsupported(resolve(try pdf()))
    }

    func testPDFMimeDoesNotBypassRasterAdmission() throws {
        assertUnsupported(resolve(try pdf(), mime: "application/pdf"))
    }

    func testPNGJPEGTIFFKeepExactBytesAndDimensions() throws {
        for type in [NSBitmapImageRep.FileType.png, .jpeg, .tiff] {
            let data = try bitmap(type)
            guard case let .data(received, dimensions) = resolve(data) else { return XCTFail("Bitmap was rejected: \(type)") }
            XCTAssertEqual(received, data)
            XCTAssertEqual(dimensions, PixelDimensions(width: 40, height: 20))
        }
    }

    func testHighResolutionTIFFKeepsPixelDimensions() throws {
        let data = try bitmap(.tiff)
        let image = try XCTUnwrap(NSBitmapImageRep(data: data))
        image.size = CGSize(width: 20, height: 10)
        let encoded = try XCTUnwrap(image.representation(using: .tiff, properties: [:]))
        guard case let .data(received, dimensions) = resolve(encoded) else { return XCTFail("TIFF rejected") }
        XCTAssertEqual(received, encoded)
        XCTAssertEqual(dimensions, PixelDimensions(width: 40, height: 20))
    }

    func testAllJPEGAndTIFFOrientationsMatchOriginalDisplayDimensions() throws {
        let bitmapData = try bitmap(.png)
        let source = try XCTUnwrap(CGImageSourceCreateWithData(bitmapData as CFData, nil))
        let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        for type in ["public.jpeg", "public.tiff"] {
            for orientation in 1 ... 8 {
                let data = NSMutableData()
                let destination = try XCTUnwrap(CGImageDestinationCreateWithData(data, type as CFString, 1, nil))
                CGImageDestinationAddImage(destination, image, [kCGImagePropertyOrientation: orientation] as CFDictionary)
                XCTAssertTrue(CGImageDestinationFinalize(destination))
                let original = try XCTUnwrap(NSImage(data: data as Data)?.cgImage(forProposedRect: nil, context: nil, hints: nil))
                guard case let .data(received, dimensions) = resolve(data as Data) else { return XCTFail("Oriented bitmap rejected") }
                XCTAssertEqual(received, data as Data)
                XCTAssertEqual(dimensions, PixelDimensions(width: Int32(original.width), height: Int32(original.height)), "\(type) orientation \(orientation)")
            }
        }
    }

    func testOversizedPixelPayloadIsRejected() throws {
        assertUnsupported(resolve(try bitmap(.png, width: 4001, height: 3000)))
    }

    func testMalformedAndEmptyPayloadsAreRejected() {
        assertUnsupported(resolve(Data()))
        assertUnsupported(resolve(Data("not a raster".utf8)))
        assertUnsupported(markdownResolveImageSource("data:image/png", limits: MarkdownSafetyLimits()))
    }

    func testRemoteAndProtocolRelativeImagesRemainUnchanged() {
        for value in ["https://example.com/image.png", "//example.com/image.png"] {
            guard case let .remote(url) = markdownResolveImageSource(value, limits: MarkdownSafetyLimits()) else { return XCTFail("Remote image rejected") }
            XCTAssertEqual(url, "https://example.com/image.png")
        }
    }
}
