import XCTest
import CoreGraphics
import IOSurface
@testable import DocumentXPC
@testable import DocumentServer

private final class OwnedDocumentPixels {
    let bytes: UnsafeMutableRawPointer
    let size: Int

    init(size: Int) {
        self.size = size
        self.bytes = .allocate(byteCount: size, alignment: 64)
        bytes.initializeMemory(as: UInt8.self, repeating: 0, count: size)
        for index in stride(from: 0, to: size, by: 4) {
            bytes.storeBytes(of: UInt8(47), toByteOffset: index, as: UInt8.self)
            bytes.storeBytes(of: UInt8(91), toByteOffset: index + 1, as: UInt8.self)
            bytes.storeBytes(of: UInt8(12), toByteOffset: index + 2, as: UInt8.self)
            bytes.storeBytes(of: UInt8(127), toByteOffset: index + 3, as: UInt8.self)
        }
    }

    deinit { bytes.deallocate() }
}

final class DocumentSurfaceImageTests: XCTestCase {
    func testServiceProviderRetainsPixelsUntilImageIsReleased() throws {
        weak var owner: OwnedDocumentPixels?
        var image: CGImage? = autoreleasepool {
            let pixels = OwnedDocumentPixels(size: 128)
            owner = pixels
            return DocumentSurfaceImage.make(owner: pixels, bytes: pixels.bytes, width: 3, height: 2, bytesPerRow: 64, allocationSize: pixels.size)
        }
        XCTAssertNotNil(image)
        XCTAssertNotNil(owner)
        XCTAssertEqual((image?.dataProvider?.data as Data?)?.count, 128)
        image = nil
        XCTAssertNil(owner)
    }

    func testServiceImageSharesOnlyPixelsAndPreservesPremultipliedPaddedRows() throws {
        let pixels = OwnedDocumentPixels(size: 128)
        let image = try XCTUnwrap(DocumentSurfaceImage.make(owner: pixels, bytes: pixels.bytes, width: 3, height: 2, bytesPerRow: 64, allocationSize: pixels.size))
        XCTAssertEqual(image.width, 3)
        XCTAssertEqual(image.height, 2)
        XCTAssertEqual(image.bytesPerRow, 64)
        XCTAssertEqual(image.alphaInfo, .premultipliedLast)
        XCTAssertEqual(image.bitmapInfo.intersection(.byteOrderMask), .byteOrderDefault)
        XCTAssertEqual(image.dataProvider?.data as Data?, Data(bytes: pixels.bytes, count: pixels.size))
        pixels.bytes.storeBytes(of: UInt8(13), as: UInt8.self)
        XCTAssertEqual((image.dataProvider?.data as Data?)?.first, 13)
    }

    func testBGRAServiceImagePreservesChannelsWithoutCopying() throws {
        let pixels = OwnedDocumentPixels(size: 128)
        let image = try XCTUnwrap(DocumentSurfaceImage.make(owner: pixels, bytes: pixels.bytes, width: 3, height: 2, bytesPerRow: 64, allocationSize: pixels.size, bgra: true))
        XCTAssertEqual(image.alphaInfo, .premultipliedFirst)
        XCTAssertEqual(image.bitmapInfo.intersection(.byteOrderMask), .byteOrder32Little)
        pixels.bytes.storeBytes(of: UInt8(13), as: UInt8.self)
        XCTAssertEqual((image.dataProvider?.data as Data?)?.first, 13)
    }

    func testServiceImageRejectsInvalidDimensionsAndTruncatedStorage() {
        let pixels = OwnedDocumentPixels(size: 128)
        for (width, height, row, size) in [(0, 2, 64, 128), (17, 2, 64, 128), (3, 2, 64, 127), (8193, 1, 32772, 32772), (3, Int.max, 64, 128)] {
            XCTAssertNil(DocumentSurfaceImage.make(owner: pixels, bytes: pixels.bytes, width: width, height: height, bytesPerRow: row, allocationSize: size))
        }
    }

    func testIOSurfaceServicePixelsMatchUnchangedAppSnapshot() throws {
        guard let surface = DocumentLimits.makeSurface(width: 7, height: 3) else { throw XCTSkip("IOSurface allocation unavailable in execution sandbox") }
        let size = surface.bytesPerRow * surface.height
        memset(surface.baseAddress, 97, size)
        let snapshot = try XCTUnwrap(DocumentLimits.image(surface))
        let borrowed = try XCTUnwrap(DocumentSurfaceImage.make(surface))
        XCTAssertEqual(snapshot.dataProvider?.data as Data?, borrowed.dataProvider?.data as Data?)
        surface.baseAddress.storeBytes(of: UInt8(1), as: UInt8.self)
        XCTAssertEqual((snapshot.dataProvider?.data as Data?)?.first, 97)
        XCTAssertEqual((borrowed.dataProvider?.data as Data?)?.first, 1)
    }
}
