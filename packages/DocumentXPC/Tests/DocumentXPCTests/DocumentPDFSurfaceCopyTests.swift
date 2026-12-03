import XCTest
import AppKit
import IOSurface
@testable import DocumentXPC
@testable import DocumentServer

final class DocumentPDFSurfaceCopyTests: XCTestCase {
    func testCompactRasterCopiesEachPixelOnceWithoutClearingThePixelArea() {
        checkCopy(sourceRow: 16, targetRow: 16, activeRow: 16, height: 7, tail: 0)
    }

    func testPaddedRasterClearsOnlyPaddingAndAllocationTail() {
        checkCopy(sourceRow: 24, targetRow: 32, activeRow: 16, height: 7, tail: 64)
    }

    private func checkCopy(sourceRow: Int, targetRow: Int, activeRow: Int, height: Int, tail: Int) {
        let source = UnsafeMutableRawPointer.allocate(byteCount: sourceRow * height, alignment: 16)
        let allocationSize = targetRow * height + tail
        let allocation = UnsafeMutableRawPointer.allocate(byteCount: allocationSize + 32, alignment: 16)
        let target = allocation.advanced(by: 16)
        defer { source.deallocate(); allocation.deallocate() }
        memset(source, 0x5a, sourceRow * height)
        memset(allocation, 0xe7, allocationSize + 32)
        memset(target, 0xff, allocationSize)
        #if DEBUG
        var cleared = 0
        DocumentReceivedPDFWire.testDidClearPixels = { cleared += $0 }
        defer { DocumentReceivedPDFWire.testDidClearPixels = nil }
        #endif
        DocumentReceivedPDFWire.initializePixels(source: source, sourceRow: sourceRow, target: target, targetRow: targetRow, activeRow: activeRow, height: height, allocationSize: targetRow * height + tail)
        for y in 0 ..< height {
            XCTAssertEqual(Data(bytes: target.advanced(by: y * targetRow), count: activeRow), Data(repeating: 0x5a, count: activeRow))
            XCTAssertEqual(Data(bytes: target.advanced(by: y * targetRow + activeRow), count: targetRow - activeRow), Data(count: targetRow - activeRow))
        }
        XCTAssertEqual(Data(bytes: target.advanced(by: targetRow * height), count: tail), Data(count: tail))
        XCTAssertEqual(Data(bytes: source, count: sourceRow * height), Data(repeating: 0x5a, count: sourceRow * height))
        XCTAssertEqual(Data(bytes: allocation, count: 16), Data(repeating: 0xe7, count: 16))
        XCTAssertEqual(Data(bytes: target.advanced(by: allocationSize), count: 16), Data(repeating: 0xe7, count: 16))
        #if DEBUG
        XCTAssertEqual(cleared, (targetRow - activeRow) * height + tail)
        #endif
    }

    func testNativeSurfaceEncodingDoesNotAllocateACompactIntermediateForPaddedRows() throws {
        let width = 401, height = 603, row = 3328
        let bytes = Data(repeating: 0x35, count: row * height)
        let provider = try XCTUnwrap(CGDataProvider(data: bytes as CFData))
        let image = try XCTUnwrap(CGImage(width: width, height: height, bitsPerComponent: 16, bitsPerPixel: 64, bytesPerRow: row, space: CGColorSpace(name: CGColorSpace.extendedLinearSRGB)!, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.floatComponents.rawValue | CGBitmapInfo.byteOrder16Little.rawValue), provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent))
        let metadata = DocumentPDFMetadata(text: "", pageCount: 1, pageSize: CGSize(width: width, height: height))
        #if DEBUG
        var compacted = 0
        DocumentReceivedPDFWire.testDidCompactPixels = { compacted += $0 }
        defer { DocumentReceivedPDFWire.testDidCompactPixels = nil }
        let encoded = DocumentReceivedPDFWire.encodeSurface(metadata: metadata, image: image)
        XCTAssertEqual(compacted, 0)
        if let encoded {
            let result = try XCTUnwrap(DocumentReceivedPDFWire.decode(metadata: encoded.metadata, surface: encoded.surface))
            XCTAssertEqual(result.image.bitsPerComponent, image.bitsPerComponent)
            XCTAssertEqual(result.image.bitsPerPixel, image.bitsPerPixel)
            XCTAssertEqual(result.image.bitmapInfo, image.bitmapInfo)
            XCTAssertEqual(result.image.colorSpace, image.colorSpace)
            let actual = try XCTUnwrap(result.image.dataProvider?.data)
            let pixels = try XCTUnwrap(CFDataGetBytePtr(actual))
            for y in 0 ..< height {
                XCTAssertEqual(Data(bytes: pixels.advanced(by: y * result.image.bytesPerRow), count: width * 8), Data(repeating: 0x35, count: width * 8))
            }
        }
        #endif
    }

    func testNativeSurfaceAllocationFailureDoesNotRejectAValidRaster() throws {
        let context = try XCTUnwrap(CGContext(data: nil, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 32, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let image = try XCTUnwrap(context.makeImage())
        let metadata = DocumentPDFMetadata(text: "", pageCount: 1, pageSize: CGSize(width: 8, height: 8))
        var rejected = false
        _ = DocumentReceivedPDFWire.encodeSurface(metadata: metadata, image: image, rejected: { rejected = true })
        XCTAssertFalse(rejected)
    }

    func testReceivedPDFServiceRouteAvoidsTheCompactIntermediate() throws {
        let data = NSMutableData()
        let consumer = try XCTUnwrap(CGDataConsumer(data: data))
        var bounds = CGRect(x: 0, y: 0, width: 401, height: 603)
        let context = try XCTUnwrap(CGContext(consumer: consumer, mediaBox: &bounds, nil))
        context.beginPDFPage(nil)
        context.setFillColor(CGColor(srgbRed: 0.3, green: 0.6, blue: 0.9, alpha: 0.7))
        context.fillEllipse(in: bounds.insetBy(dx: 12, dy: 21))
        context.endPDFPage()
        context.closePDF()
        let image = try XCTUnwrap(NSImage(data: data as Data)?.cgImage(forProposedRect: nil, context: nil, hints: nil))
        XCTAssertGreaterThan(image.bytesPerRow, image.width * image.bitsPerPixel / 8)
        #if DEBUG
        var compacted = 0
        DocumentReceivedPDFWire.testDidCompactPixels = { compacted += $0 }
        defer { DocumentReceivedPDFWire.testDidCompactPixels = nil }
        _ = DocumentParser.renderReceivedPDFSurface(data: data as Data)
        XCTAssertEqual(compacted, 0)
        #endif
    }

    func testUnsupportedNativeProfileStillRequestsTheExistingColorConversionFallback() throws {
        let context = try XCTUnwrap(CGContext(data: nil, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 32, space: CGColorSpace(name: CGColorSpace.adobeRGB1998)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let image = try XCTUnwrap(context.makeImage())
        let metadata = DocumentPDFMetadata(text: "", pageCount: 1, pageSize: CGSize(width: 8, height: 8))
        var rejected = false
        XCTAssertNil(DocumentReceivedPDFWire.encodeSurface(metadata: metadata, image: image, rejected: { rejected = true }))
        XCTAssertTrue(rejected)
    }
}
