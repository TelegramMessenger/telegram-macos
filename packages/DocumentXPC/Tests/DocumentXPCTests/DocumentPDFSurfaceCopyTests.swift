import XCTest
import AppKit
import IOSurface
@testable import DocumentXPC
@testable import DocumentServer
import BoundedMemory

final class DocumentPDFSurfaceCopyTests: XCTestCase {
    private func checkCopy(sourceRow: Int, targetRow: Int, activeRow: Int, height: Int, tail: Int) throws {
        let source = Data(repeating: 0x5a, count: sourceRow * height) as NSData
        let allocationSize = targetRow * height + tail
        guard let allocation = DocumentLimits.makeSurface(width: 64, height: 8, clear: false) else { throw XCTSkip("IOSurface is unavailable") }
        XCTAssertTrue(SurfaceBytes.write(Data(repeating: 0xe7, count: allocationSize + 32), to: allocation, at: 0))
        let target = DocumentReceivedPDFWire.PixelTarget.region(allocation, 16 ..< 16 + allocationSize)
        let bytes = { (offset: Int, count: Int) in SurfaceBytes.copy(allocation, offset: offset, count: count) }
        #if DEBUG
        var cleared = 0
        DocumentReceivedPDFWire.testDidClearPixels = { cleared += $0 }
        defer { DocumentReceivedPDFWire.testDidClearPixels = nil }
        #endif
        XCTAssertTrue(DocumentReceivedPDFWire.initializePixels(source: source, sourceRow: sourceRow, target: target, targetRow: targetRow, activeRow: activeRow, height: height))
        for y in 0 ..< height {
            XCTAssertEqual(bytes(16 + y * targetRow, activeRow), Data(repeating: 0x5a, count: activeRow))
            XCTAssertEqual(bytes(16 + y * targetRow + activeRow, targetRow - activeRow), Data(count: targetRow - activeRow))
        }
        XCTAssertEqual(bytes(16 + targetRow * height, tail), Data(count: tail))
        XCTAssertEqual(bytes(0, 16), Data(repeating: 0xe7, count: 16))
        XCTAssertEqual(bytes(16 + allocationSize, 16), Data(repeating: 0xe7, count: 16))
        #if DEBUG
        XCTAssertEqual(cleared, (targetRow - activeRow) * height + tail)
        #endif
    }

    func testCompactAndPaddedRasterCopiesClearOnlyPaddingAndTail() throws {
        try checkCopy(sourceRow: 16, targetRow: 16, activeRow: 16, height: 7, tail: 0)
        try checkCopy(sourceRow: 24, targetRow: 32, activeRow: 16, height: 7, tail: 64)
    }

    func testRejectRowsOutsideEitherAllocation() throws {
        let source = Data(count: 32) as NSData
        guard let surface = DocumentLimits.makeSurface(width: 8, height: 8) else { throw XCTSkip("IOSurface is unavailable") }
        let target = DocumentReceivedPDFWire.PixelTarget.region(surface, 0 ..< 32)
        for region in [-1 ..< 31, surface.allocationSize - 31 ..< surface.allocationSize + 1, 0 ..< 0, surface.allocationSize ..< surface.allocationSize] {
            XCTAssertFalse(DocumentReceivedPDFWire.initializePixels(source: source, sourceRow: 16, target: .region(surface, region), targetRow: 16, activeRow: 16, height: 2))
        }
        XCTAssertFalse(DocumentReceivedPDFWire.initializePixels(source: Data(count: 31) as NSData, sourceRow: 16, target: target, targetRow: 16, activeRow: 16, height: 2))
        XCTAssertFalse(DocumentReceivedPDFWire.initializePixels(source: Data() as NSData, sourceRow: 16, target: target, targetRow: 16, activeRow: 16, height: 1))
        for row in [0, 15, 17, Int.max] {
            XCTAssertFalse(DocumentReceivedPDFWire.initializePixels(source: source, sourceRow: row, target: target, targetRow: 16, activeRow: 16, height: 2))
            XCTAssertFalse(DocumentReceivedPDFWire.initializePixels(source: source, sourceRow: 16, target: target, targetRow: row, activeRow: 16, height: 2))
        }
        for offset in [-1, 1, Int.max] {
            XCTAssertFalse(DocumentReceivedPDFWire.initializePixels(source: source, offset: offset, sourceRow: 16, target: target, targetRow: 16, activeRow: 16, height: 2))
        }
        for height in [0, 3, Int.max] {
            XCTAssertFalse(DocumentReceivedPDFWire.initializePixels(source: source, sourceRow: 16, target: target, targetRow: 16, activeRow: 16, height: height))
        }
    }

    func testNativeSurfaceEncodingAvoidsCompactIntermediateAndHandlesFallbacks() throws {
        let width = 401, height = 603, row = 3328
        let provider = try XCTUnwrap(CGDataProvider(data: Data(repeating: 0x35, count: row * height) as CFData))
        let image = try XCTUnwrap(CGImage(width: width, height: height, bitsPerComponent: 16, bitsPerPixel: 64, bytesPerRow: row, space: CGColorSpace(name: CGColorSpace.extendedLinearSRGB)!, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.floatComponents.rawValue | CGBitmapInfo.byteOrder16Little.rawValue), provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent))
        let metadata = DocumentPDFMetadata(text: "", pageCount: 1, pageSize: CGSize(width: width, height: height))
        #if DEBUG
        var compacted = 0
        DocumentReceivedPDFWire.testDidCompactPixels = { compacted += $0 }
        defer { DocumentReceivedPDFWire.testDidCompactPixels = nil }
        if let encoded = DocumentReceivedPDFWire.encodeSurface(metadata: metadata, image: image) {
            let result = try XCTUnwrap(DocumentReceivedPDFWire.decode(metadata: encoded.metadata, surface: encoded.surface))
            XCTAssertEqual(result.image.bitmapInfo, image.bitmapInfo)
            XCTAssertEqual(result.image.colorSpace, image.colorSpace)
            XCTAssertEqual(try activePixels(result.image), Data(repeating: 0x35, count: width * height * 8))
        }
        let pdf = try makeTestPDF(width: 401, height: 603) { context in
            context.setFillColor(CGColor(srgbRed: 0.3, green: 0.6, blue: 0.9, alpha: 0.7))
            context.fillEllipse(in: CGRect(x: 12, y: 21, width: 377, height: 561))
        }
        _ = DocumentParser.renderReceivedPDFSurface(data: pdf)
        XCTAssertEqual(compacted, 0)
        #endif

        var validRejected = false
        _ = DocumentReceivedPDFWire.encodeSurface(metadata: DocumentPDFMetadata(text: "", pageCount: 1, pageSize: CGSize(width: 8, height: 8)), image: try makeTestImage(), rejected: { validRejected = true })
        XCTAssertFalse(validRejected)

        var adobeRejected = false
        XCTAssertNil(DocumentReceivedPDFWire.encodeSurface(metadata: DocumentPDFMetadata(text: "", pageCount: 1, pageSize: CGSize(width: 8, height: 8)), image: try makeTestImage(space: CGColorSpace(name: CGColorSpace.adobeRGB1998)!), rejected: { adobeRejected = true }))
        XCTAssertTrue(adobeRejected)
    }
}
