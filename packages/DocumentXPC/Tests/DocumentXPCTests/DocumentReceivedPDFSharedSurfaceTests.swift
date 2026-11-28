import XCTest
import AppKit
import IOSurface
@testable import DocumentXPC
@testable import DocumentServer

final class DocumentReceivedPDFSharedSurfaceTests: XCTestCase {
    private func requireSurface() throws {
        try XCTSkipIf(DocumentLimits.makeSurface(width: 8, height: 8) == nil, "IOSurface allocation unavailable")
    }

    private func image(width: Int = 401, height: Int = 603, half: Bool = true) throws -> CGImage {
        let space = half ? CGColorSpace(name: CGColorSpace.extendedLinearSRGB)! : CGColorSpaceCreateDeviceRGB()
        let info = half ? CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.floatComponents.rawValue | CGBitmapInfo.byteOrder16Little.rawValue : CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        let context = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: half ? 16 : 8, bytesPerRow: width * (half ? 8 : 4), space: space, bitmapInfo: info))
        context.setFillColor(CGColor(srgbRed: 0.17, green: 0.43, blue: 0.79, alpha: 0.61))
        context.fillEllipse(in: CGRect(x: 2, y: 1, width: width - 4, height: height - 2))
        return try XCTUnwrap(context.makeImage())
    }

    private func metadata(_ image: CGImage) -> DocumentPDFMetadata {
        DocumentPDFMetadata(text: "", pageCount: 1, pageSize: CGSize(width: image.width, height: image.height))
    }

    private func pixels(_ image: CGImage) throws -> Data {
        let source = try XCTUnwrap(image.dataProvider?.data)
        let address = try XCTUnwrap(CFDataGetBytePtr(source))
        let row = image.width * image.bitsPerPixel / 8
        var result = Data()
        for y in 0 ..< image.height { result.append(address.advanced(by: image.bytesPerRow * y), count: row) }
        return result
    }

    func testSurfaceLayoutAllowsBoundedNativePrecisionAndAlignedRows() {
        for pixelBytes in [4, 8] {
            let format: UInt32 = pixelBytes == 8 ? 0x52476841 : 0x42475241
            let layout = DocumentReceivedPDFWire.SurfaceLayout(width: 401, height: 603, pixelBytes: pixelBytes, bytesPerRow: 4096, allocationSize: 4096 * 603 + 4096, planeCount: 0, pixelFormat: format)
            XCTAssertTrue(layout.isValid(width: 401, height: 603, pixelBytes: pixelBytes, format: format))
        }
    }

    func testSurfaceLayoutRejectsTruncatedAndOversizedStorage() {
        for layout in [
            DocumentReceivedPDFWire.SurfaceLayout(width: 8, height: 8, pixelBytes: 8, bytesPerRow: 63, allocationSize: 512, planeCount: 0, pixelFormat: 0x52476841),
            DocumentReceivedPDFWire.SurfaceLayout(width: 8, height: 8, pixelBytes: 8, bytesPerRow: 64, allocationSize: 511, planeCount: 0, pixelFormat: 0x52476841),
            DocumentReceivedPDFWire.SurfaceLayout(width: 8, height: 8, pixelBytes: 8, bytesPerRow: Int.max, allocationSize: Int.max, planeCount: 0, pixelFormat: 0x52476841),
            DocumentReceivedPDFWire.SurfaceLayout(width: 8, height: 8, pixelBytes: 8, bytesPerRow: 64, allocationSize: DocumentLimits.maximumPixelBytes + 1, planeCount: 0, pixelFormat: 0x52476841)
        ] {
            XCTAssertFalse(layout.isValid(width: 8, height: 8, pixelBytes: 8, format: 0x52476841))
        }
    }

    func testSurfaceLayoutRejectsWrongGeometryPlanesAndPrecision() {
        let layout = DocumentReceivedPDFWire.SurfaceLayout(width: 8, height: 8, pixelBytes: 8, bytesPerRow: 64, allocationSize: 512, planeCount: 0, pixelFormat: 0x52476841)
        XCTAssertFalse(layout.isValid(width: 9, height: 8, pixelBytes: 8, format: 0x52476841))
        XCTAssertFalse(layout.isValid(width: 8, height: 9, pixelBytes: 8, format: 0x52476841))
        XCTAssertFalse(layout.isValid(width: 8, height: 8, pixelBytes: 4, format: 0x52476841))
        XCTAssertFalse(layout.isValid(width: 8, height: 8, pixelBytes: 8, format: 0x42475241))
        let planar = DocumentReceivedPDFWire.SurfaceLayout(width: 8, height: 8, pixelBytes: 8, bytesPerRow: 64, allocationSize: 512, planeCount: 1, pixelFormat: 0x52476841)
        XCTAssertFalse(planar.isValid(width: 8, height: 8, pixelBytes: 8, format: 0x52476841))
        for width in [0, 8193, Int.max] {
            let invalid = DocumentReceivedPDFWire.SurfaceLayout(width: width, height: 8, pixelBytes: 8, bytesPerRow: 64, allocationSize: 512, planeCount: 0, pixelFormat: 0x52476841)
            XCTAssertFalse(invalid.isValid(width: width, height: 8, pixelBytes: 8, format: 0x52476841))
        }
    }

    func testNativeHalfFloatAndBGRAPixelsRetainExactProfileAndPrecision() throws {
        try requireSurface()
        for half in [true, false] {
            let source = try image(half: half)
            let parts = try XCTUnwrap(DocumentReceivedPDFWire.encodeSurface(metadata: metadata(source), image: source))
            XCTAssertLessThan(parts.metadata.count, 1024)
            let actual = try XCTUnwrap(DocumentReceivedPDFWire.decode(metadata: parts.metadata, surface: parts.surface))
            XCTAssertEqual(actual.image.bitsPerComponent, source.bitsPerComponent)
            XCTAssertEqual(actual.image.bitsPerPixel, source.bitsPerPixel)
            XCTAssertEqual(actual.image.bitmapInfo, source.bitmapInfo)
            XCTAssertEqual(actual.image.colorSpace, source.colorSpace)
            XCTAssertEqual(try pixels(actual.image), try pixels(source))
        }
    }

    func testSharedProviderRetainsSurfaceWithoutCopyingRasterBytes() throws {
        try requireSurface()
        let source = try image(width: 400, height: 600)
        weak var retainedSurface: IOSurface?
        let page: DocumentPDFPage = try autoreleasepool {
            let parts = try XCTUnwrap(DocumentReceivedPDFWire.encodeSurface(metadata: metadata(source), image: source))
            retainedSurface = parts.surface
            return try XCTUnwrap(DocumentReceivedPDFWire.decode(metadata: parts.metadata, surface: parts.surface))
        }
        XCTAssertNotNil(retainedSurface)
        XCTAssertEqual(try pixels(page.image), try pixels(source))
    }

    func testSurfaceValidationRejectsInconsistentDimensionsAndMetadata() throws {
        try requireSurface()
        let source = try image(width: 8, height: 8)
        let parts = try XCTUnwrap(DocumentReceivedPDFWire.encodeSurface(metadata: metadata(source), image: source))
        let wrong = try XCTUnwrap(DocumentLimits.makeSurface(width: 8, height: 8))
        XCTAssertNil(DocumentReceivedPDFWire.decode(metadata: parts.metadata, surface: wrong))
        XCTAssertNil(DocumentReceivedPDFWire.decode(metadata: Data(parts.metadata.dropLast()), surface: parts.surface))
        var changed = parts.metadata
        changed.withUnsafeMutableBytes { $0.storeBytes(of: UInt32(128).littleEndian, toByteOffset: 16, as: UInt32.self) }
        XCTAssertNil(DocumentReceivedPDFWire.decode(metadata: changed, surface: parts.surface))
    }
}
