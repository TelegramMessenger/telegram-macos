import XCTest
import AppKit
@testable import DocumentXPC
@testable import DocumentServer

final class DocumentReceivedPDFSplitTests: XCTestCase {
    private func rawImage(_ bytes: Data, width: Int, height: Int, row: Int, half: Bool = false) throws -> CGImage {
        let provider = try XCTUnwrap(CGDataProvider(data: bytes as CFData))
        let info = CGImageAlphaInfo.premultipliedLast.rawValue | (half ? CGBitmapInfo.floatComponents.rawValue | CGBitmapInfo.byteOrder16Little.rawValue : 0)
        return try XCTUnwrap(CGImage(width: width, height: height, bitsPerComponent: half ? 16 : 8, bitsPerPixel: half ? 64 : 32, bytesPerRow: row, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGBitmapInfo(rawValue: info), provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent))
    }

    private func metadata(_ image: CGImage) -> DocumentPDFMetadata {
        DocumentPDFMetadata(text: "", pageCount: 1, pageSize: CGSize(width: image.width, height: image.height))
    }

    func testSplitWirePreservesHalfFloatPixelsAndOmitsRowPadding() throws {
        let source = try makeTestImage(width: 13, height: 7, space: CGColorSpace(name: CGColorSpace.extendedLinearSRGB)!, half: true) { context in
            context.setFillColor(CGColor(srgbRed: 0.72, green: 0.31, blue: 0.11, alpha: 0.7))
            context.fill(CGRect(x: 0, y: 0, width: 13, height: 7))
        }
        let expected = try XCTUnwrap(source.dataProvider?.data) as Data
        let result: DocumentPDFPage = try autoreleasepool {
            let parts = try XCTUnwrap(DocumentReceivedPDFWire.encodeParts(metadata: metadata(source), image: source))
            XCTAssertEqual(parts.pixels as Data, expected)
            XCTAssertLessThan(parts.metadata.count, 1024)
            return try XCTUnwrap(DocumentReceivedPDFWire.decode(metadata: parts.metadata, pixels: parts.pixels))
        }
        XCTAssertEqual(result.image.bitsPerComponent, 16)
        XCTAssertEqual(result.image.bitsPerPixel, 64)
        XCTAssertEqual(result.image.bitmapInfo, source.bitmapInfo)
        XCTAssertEqual(result.image.colorSpace, source.colorSpace)
        XCTAssertEqual(try XCTUnwrap(result.image.dataProvider?.data) as Data, expected)

        let padded = Data([10, 20, 30, 255, 40, 50, 60, 255, 0xaa, 0xaa, 0xaa, 0xaa, 70, 80, 90, 255, 100, 110, 120, 255, 0xaa, 0xaa, 0xaa, 0xaa, 0xbb, 0xbb, 0xbb, 0xbb])
        let paddedImage = try rawImage(padded, width: 2, height: 2, row: 12)
        let parts = try XCTUnwrap(DocumentReceivedPDFWire.encodeParts(metadata: metadata(paddedImage), image: paddedImage))
        XCTAssertEqual(parts.pixels as Data, Data([10, 20, 30, 255, 40, 50, 60, 255, 70, 80, 90, 255, 100, 110, 120, 255]))
        XCTAssertEqual(try XCTUnwrap(DocumentReceivedPDFWire.decode(metadata: parts.metadata, pixels: parts.pixels)).image.bytesPerRow, 8)
    }

    func testSplitWireRejectsMalformedHeadersPixelsAndDistinguishesProfileChanges() throws {
        let source = try rawImage(Data(repeating: 0, count: 16), width: 2, height: 2, row: 8)
        let parts = try XCTUnwrap(DocumentReceivedPDFWire.encodeParts(metadata: metadata(source), image: source))
        var invalidFormat = parts.metadata
        invalidFormat.replaceSubrange(16 ..< 20, with: (0 ..< 4).map { UInt8(truncatingIfNeeded: UInt32(128) >> (8 * $0)) })
        var invalidColor = parts.metadata
        invalidColor.replaceSubrange(24 ..< 28, with: (0 ..< 4).map { UInt8(truncatingIfNeeded: UInt32(100) >> (8 * $0)) })
        for header in [Data(parts.metadata.dropLast()), parts.metadata + Data([0]), invalidFormat, invalidColor] {
            XCTAssertNil(DocumentReceivedPDFWire.decode(metadata: header, pixels: parts.pixels))
            XCTAssertFalse(DocumentReceivedPDFWire.hasDisplayProfileMismatch(metadata: header, pixels: parts.pixels))
        }
        for pixels in [Data((parts.pixels as Data).dropLast()), (parts.pixels as Data) + Data([0])] {
            XCTAssertNil(DocumentReceivedPDFWire.decode(metadata: parts.metadata, pixels: pixels as NSData))
            XCTAssertFalse(DocumentReceivedPDFWire.hasDisplayProfileMismatch(metadata: parts.metadata, pixels: pixels as NSData))
        }
        var changed = Data(parts.metadata.prefix(28))
        changed.replaceSubrange(24 ..< 28, with: (0 ..< 4).map { UInt8(truncatingIfNeeded: UInt32.max >> (8 * $0)) })
        changed.append(Data(repeating: 0xff, count: 32))
        changed.append(parts.metadata.dropFirst(28))
        XCTAssertNil(DocumentReceivedPDFWire.decode(metadata: changed, pixels: parts.pixels))
        XCTAssertTrue(DocumentReceivedPDFWire.hasDisplayProfileMismatch(metadata: changed, pixels: parts.pixels))
        XCTAssertFalse(DocumentReceivedPDFWire.hasDisplayProfileMismatch(metadata: Data(changed.dropLast()), pixels: parts.pixels))
        XCTAssertFalse(DocumentReceivedPDFWire.hasDisplayProfileMismatch(metadata: changed, pixels: Data((parts.pixels as Data).dropLast()) as NSData))
    }

    func testSplitParserPreservesBetaRasterAndSRGBFallback() throws {
        let data = try makeTestPDF(width: 401, height: 603) { context in
            context.setFillColor(CGColor(srgbRed: 0.1, green: 0.4, blue: 0.7, alpha: 0.7))
            context.fillEllipse(in: CGRect(x: 17, y: 31, width: 223, height: 407))
        }
        let source = try XCTUnwrap(NSImage(data: data))
        let expected = try XCTUnwrap(source.cgImage(forProposedRect: nil, context: nil, hints: nil))
        let parts = try XCTUnwrap(DocumentParser.renderReceivedPDFPreviewParts(data: data))
        let actual = try XCTUnwrap(DocumentReceivedPDFWire.decode(metadata: parts.metadata, pixels: parts.pixels))
        XCTAssertEqual(actual.imageSize, source.size)
        XCTAssertEqual(actual.image.width, expected.width)
        XCTAssertEqual(actual.image.height, expected.height)
        XCTAssertEqual(actual.image.bitsPerComponent, expected.bitsPerComponent)
        XCTAssertEqual(actual.image.colorSpace, expected.colorSpace)
        XCTAssertEqual(actual.image.bitmapInfo, expected.bitmapInfo)
        XCTAssertEqual(try activePixels(actual.image), try activePixels(expected))

        let adobe = try makeTestImage(space: CGColorSpace(name: CGColorSpace.adobeRGB1998)!) { context in
            context.setFillColor(CGColor(red: 0.8, green: 0.3, blue: 0.2, alpha: 0.7))
            context.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
        }
        let value = metadata(adobe)
        XCTAssertNil(DocumentReceivedPDFWire.encodeParts(metadata: value, image: adobe))
        let expectedFallback = try XCTUnwrap(DocumentNaturalWire.decode(try XCTUnwrap(DocumentNaturalWire.encode(metadata: value) { DocumentParser.copyNaturalRaster(adobe, to: $0); return true })))
        let fallbackParts = try XCTUnwrap(DocumentParser.receivedPDFPreviewParts(metadata: value, image: adobe))
        let actualFallback = try XCTUnwrap(DocumentReceivedPDFWire.decode(metadata: fallbackParts.metadata, pixels: fallbackParts.pixels))
        XCTAssertEqual(actualFallback.image.colorSpace, expectedFallback.image.colorSpace)
        XCTAssertEqual(try activePixels(actualFallback.image), try activePixels(expectedFallback.image))
    }

    func testDispatchDataStorageAvoidsCopiesRetainsLifetimeAndIsolatesMutableCopies() throws {
        for half in [false, true] {
            let pixelBytes = half ? 8 : 4
            let compact = try rawImage(Data(repeating: 0x34, count: 40 * 30 * pixelBytes), width: 40, height: 30, row: 40 * pixelBytes, half: half)
            let provider = try XCTUnwrap(compact.dataProvider?.data)
            let parts = try XCTUnwrap(DocumentParser.receivedPDFPreviewParts(metadata: metadata(compact), image: compact))
            XCTAssertEqual(NSStringFromClass(type(of: parts.pixels)), "OS_dispatch_data")
            XCTAssertEqual(parts.pixels.bytes, (provider as NSData).bytes)
            XCTAssertEqual(try XCTUnwrap(DocumentReceivedPDFWire.decode(metadata: parts.metadata, pixels: parts.pixels)?.image.dataProvider?.data) as Data, provider as Data)

            let padded = try rawImage(Data(repeating: 0x34, count: (40 * pixelBytes + 16) * 30), width: 40, height: 30, row: 40 * pixelBytes + 16, half: half)
            let paddedParts = try XCTUnwrap(DocumentParser.receivedPDFPreviewParts(metadata: metadata(padded), image: padded))
            XCTAssertEqual(NSStringFromClass(type(of: paddedParts.pixels)), "OS_dispatch_data")
            XCTAssertEqual(paddedParts.pixels as Data, Data(repeating: 0x34, count: 40 * 30 * pixelBytes))
        }
        weak var storage: NSData?
        var page: DocumentPDFPage?
        try autoreleasepool {
            let image = try rawImage(Data(repeating: 0x34, count: 40 * 30 * 8), width: 40, height: 30, row: 320, half: true)
            let p = try XCTUnwrap(DocumentParser.receivedPDFPreviewParts(metadata: metadata(image), image: image))
            storage = p.pixels
            page = try XCTUnwrap(DocumentReceivedPDFWire.decode(metadata: p.metadata, pixels: p.pixels))
            let mutable = try XCTUnwrap(p.pixels.mutableCopy() as? NSMutableData)
            let isolated = try XCTUnwrap(DocumentReceivedPDFWire.decode(metadata: p.metadata, pixels: mutable))
            memset(mutable.mutableBytes, 0, mutable.length)
            XCTAssertEqual(try XCTUnwrap(isolated.image.dataProvider?.data) as Data, p.pixels as Data)
        }
        XCTAssertNotNil(storage)
        autoreleasepool { page = nil }
        XCTAssertNil(storage)

        let pdf = try makeTestPDF(width: 40, height: 30) { context in
            context.setFillColor(CGColor(srgbRed: 0.2, green: 0.4, blue: 0.7, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: 40, height: 30))
        }
        XCTAssertEqual(NSStringFromClass(type(of: try XCTUnwrap(DocumentParser.renderReceivedPDFPreviewParts(data: pdf)).pixels)), "OS_dispatch_data")
        #if DEBUG
        let session = try makeDebugSession()
        awaitCallback("service dispatch pixels") { done in
            session.renderReceivedPDFPreview(pdf, request: 1) { metadata, pixels in
                XCTAssertFalse(Thread.isMainThread)
                XCTAssertEqual(pixels.map { NSStringFromClass(type(of: $0)) }, "OS_dispatch_data")
                XCTAssertNotNil(metadata.flatMap { m in pixels.flatMap { DocumentReceivedPDFWire.decode(metadata: m, pixels: $0) } })
                done()
            }
        }
        #endif
    }
}
