import XCTest
import AppKit
@testable import DocumentXPC
@testable import DocumentServer

final class DocumentReceivedPDFSplitTests: XCTestCase {
    private var package: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    }

    func testReceivedPreviewReturnsNativeProviderSeparatelyFromItsHeader() throws {
        let wire = try String(contentsOf: package.appendingPathComponent("Sources/DocumentXPC/DocumentReceivedPDFWire.swift"))
        let parser = try String(contentsOf: package.appendingPathComponent("Sources/DocumentServer/DocumentParser.swift"))
        XCTAssertTrue(wire.contains("public static func encodeParts("))
        XCTAssertTrue(parser.contains("public static func renderReceivedPDFPreviewParts("))
        XCTAssertTrue(wire.contains("pixels: source as NSData"))
    }

    private func image(_ bytes: Data, width: Int, height: Int, row: Int) throws -> CGImage {
        let provider = try XCTUnwrap(CGDataProvider(data: bytes as CFData))
        return try XCTUnwrap(CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: row, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue), provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent))
    }

    private func metadata(_ image: CGImage) -> DocumentPDFMetadata {
        DocumentPDFMetadata(text: "", pageCount: 1, pageSize: CGSize(width: image.width, height: image.height))
    }

    private func activePixels(_ image: CGImage) throws -> Data {
        let source = try XCTUnwrap(image.dataProvider?.data)
        let pixels = try XCTUnwrap(CFDataGetBytePtr(source))
        let row = image.width * image.bitsPerPixel / 8
        var result = Data()
        for y in 0 ..< image.height { result.append(pixels.advanced(by: y * image.bytesPerRow), count: row) }
        return result
    }

    func testSplitWirePreservesHalfFloatPixelsAndOwnsThemAfterReplyRelease() throws {
        let context = try XCTUnwrap(CGContext(data: nil, width: 13, height: 7, bitsPerComponent: 16, bytesPerRow: 13 * 8, space: CGColorSpace(name: CGColorSpace.extendedLinearSRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.floatComponents.rawValue | CGBitmapInfo.byteOrder16Little.rawValue))
        context.setFillColor(CGColor(srgbRed: 0.72, green: 0.31, blue: 0.11, alpha: 0.7))
        context.fill(CGRect(x: 0, y: 0, width: 13, height: 7))
        let source = try XCTUnwrap(context.makeImage())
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
    }

    func testSplitWireOmitsNativeRowPaddingAndProviderTail() throws {
        let pixels = Data([10, 20, 30, 255, 40, 50, 60, 255, 0xaa, 0xaa, 0xaa, 0xaa, 70, 80, 90, 255, 100, 110, 120, 255, 0xaa, 0xaa, 0xaa, 0xaa, 0xbb, 0xbb, 0xbb, 0xbb])
        let source = try image(pixels, width: 2, height: 2, row: 12)
        let parts = try XCTUnwrap(DocumentReceivedPDFWire.encodeParts(metadata: metadata(source), image: source))
        XCTAssertEqual(parts.pixels as Data, Data([10, 20, 30, 255, 40, 50, 60, 255, 70, 80, 90, 255, 100, 110, 120, 255]))
        let decoded = try XCTUnwrap(DocumentReceivedPDFWire.decode(metadata: parts.metadata, pixels: parts.pixels))
        XCTAssertEqual(decoded.image.bytesPerRow, 8)
    }

    func testSplitWireRejectsMalformedHeadersAndPixelLengths() throws {
        let source = try image(Data(repeating: 0, count: 16), width: 2, height: 2, row: 8)
        let parts = try XCTUnwrap(DocumentReceivedPDFWire.encodeParts(metadata: metadata(source), image: source))
        var invalidFormat = parts.metadata
        invalidFormat.withUnsafeMutableBytes { $0.storeBytes(of: UInt32(128).littleEndian, toByteOffset: 16, as: UInt32.self) }
        var invalidColor = parts.metadata
        invalidColor.withUnsafeMutableBytes { $0.storeBytes(of: UInt32(100).littleEndian, toByteOffset: 24, as: UInt32.self) }
        for header in [Data(parts.metadata.dropLast()), parts.metadata + Data([0]), invalidFormat, invalidColor] {
            XCTAssertNil(DocumentReceivedPDFWire.decode(metadata: header, pixels: parts.pixels))
            XCTAssertFalse(DocumentReceivedPDFWire.hasDisplayProfileMismatch(metadata: header, pixels: parts.pixels))
        }
        for pixels in [Data((parts.pixels as Data).dropLast()), (parts.pixels as Data) + Data([0])] {
            XCTAssertNil(DocumentReceivedPDFWire.decode(metadata: parts.metadata, pixels: pixels))
            XCTAssertFalse(DocumentReceivedPDFWire.hasDisplayProfileMismatch(metadata: parts.metadata, pixels: pixels))
        }
    }

    func testSplitWireDistinguishesProfileChangesFromMalformedReplies() throws {
        let source = try image(Data(repeating: 0, count: 16), width: 2, height: 2, row: 8)
        let parts = try XCTUnwrap(DocumentReceivedPDFWire.encodeParts(metadata: metadata(source), image: source))
        var changed = Data(parts.metadata.prefix(28))
        changed.withUnsafeMutableBytes { $0.storeBytes(of: UInt32.max.littleEndian, toByteOffset: 24, as: UInt32.self) }
        changed.append(Data(repeating: 0xff, count: 32))
        changed.append(parts.metadata.dropFirst(28))
        XCTAssertNil(DocumentReceivedPDFWire.decode(metadata: changed, pixels: parts.pixels))
        XCTAssertTrue(DocumentReceivedPDFWire.hasDisplayProfileMismatch(metadata: changed, pixels: parts.pixels))
        XCTAssertFalse(DocumentReceivedPDFWire.hasDisplayProfileMismatch(metadata: Data(changed.dropLast()), pixels: parts.pixels))
        XCTAssertFalse(DocumentReceivedPDFWire.hasDisplayProfileMismatch(metadata: changed, pixels: Data((parts.pixels as Data).dropLast())))
    }

    func testSplitParserPreservesTheBetaNativePDFRaster() throws {
        let data = NSMutableData()
        var bounds = CGRect(x: 0, y: 0, width: 401, height: 603)
        let consumer = try XCTUnwrap(CGDataConsumer(data: data))
        let context = try XCTUnwrap(CGContext(consumer: consumer, mediaBox: &bounds, nil))
        context.beginPDFPage(nil)
        context.setFillColor(CGColor(srgbRed: 0.1, green: 0.4, blue: 0.7, alpha: 0.7))
        context.fillEllipse(in: CGRect(x: 17, y: 31, width: 223, height: 407))
        context.endPDFPage()
        context.closePDF()
        let source = try XCTUnwrap(NSImage(data: data as Data))
        let expected = try XCTUnwrap(source.cgImage(forProposedRect: nil, context: nil, hints: nil))
        let parts = try XCTUnwrap(DocumentParser.renderReceivedPDFPreviewParts(data: data as Data))
        let actual = try XCTUnwrap(DocumentReceivedPDFWire.decode(metadata: parts.metadata, pixels: parts.pixels))
        XCTAssertEqual(actual.imageSize, source.size)
        XCTAssertEqual(actual.image.width, expected.width)
        XCTAssertEqual(actual.image.height, expected.height)
        XCTAssertEqual(actual.image.bitsPerComponent, expected.bitsPerComponent)
        XCTAssertEqual(actual.image.bitsPerPixel, expected.bitsPerPixel)
        XCTAssertEqual(actual.image.colorSpace, expected.colorSpace)
        XCTAssertEqual(actual.image.bitmapInfo, expected.bitmapInfo)
        XCTAssertEqual(try activePixels(actual.image), try activePixels(expected))
    }

    func testUnsupportedNativeColorSpaceRetainsTheHelperSRGBFallback() throws {
        let context = try XCTUnwrap(CGContext(data: nil, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 32, space: CGColorSpace(name: CGColorSpace.adobeRGB1998)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(red: 0.8, green: 0.3, blue: 0.2, alpha: 0.7))
        context.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
        let source = try XCTUnwrap(context.makeImage())
        let value = metadata(source)
        XCTAssertNil(DocumentReceivedPDFWire.encodeParts(metadata: value, image: source))
        let old = try XCTUnwrap(DocumentNaturalWire.encode(metadata: value) { bytes in
            guard let target = CGContext(data: bytes.baseAddress, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 32, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return false }
            DocumentParser.copyNaturalRaster(source, to: target)
            return true
        })
        let expected = try XCTUnwrap(DocumentNaturalWire.decode(old))
        let parts = try XCTUnwrap(DocumentParser.receivedPDFPreviewParts(metadata: value, image: source))
        let actual = try XCTUnwrap(DocumentReceivedPDFWire.decode(metadata: parts.metadata, pixels: parts.pixels))
        XCTAssertEqual(actual.imageSize, expected.imageSize)
        XCTAssertEqual(actual.image.colorSpace, expected.image.colorSpace)
        XCTAssertEqual(actual.image.bitmapInfo, expected.image.bitmapInfo)
        XCTAssertEqual(try activePixels(actual.image), try activePixels(expected.image))
    }
}
