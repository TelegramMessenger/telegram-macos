import BoundedMemory
import XCTest
import IOSurface
import CoreVideo
import MediaDecodeTransport
@testable import MediaDecodeXPC

final class MediaDecodePixelTests: XCTestCase {
    func testPlaneValidationAndUndersizedBGRARowRejection() throws {
        XCTAssertTrue(MediaDecodeLimits.validPlane(width: 1920, height: 1080, bytesPerRow: 7680, bytesPerElement: 4, offset: 0, allocationSize: 8294400))
        XCTAssertFalse(MediaDecodeLimits.validPlane(width: 1920, height: 1080, bytesPerRow: 64, bytesPerElement: 4, offset: 0, allocationSize: 8294400))
        XCTAssertFalse(MediaDecodeLimits.validPlane(width: 1920, height: 1080, bytesPerRow: 7680, bytesPerElement: 4, offset: 1, allocationSize: 8294400))
        XCTAssertFalse(MediaDecodeLimits.validPlane(width: 1920, height: 1080, bytesPerRow: Int.max, bytesPerElement: 4, offset: 0, allocationSize: 8294400))
        XCTAssertFalse(MediaDecodeLimits.validPlane(width: Int.max, height: 1, bytesPerRow: Int.max, bytesPerElement: 4, offset: 0, allocationSize: 8294400))
        XCTAssertFalse(MediaDecodeLimits.validPlane(width: 1920, height: 1080, bytesPerRow: 7680, bytesPerElement: 4, offset: -1, allocationSize: 8294400))

        if let surface = IOSurface(properties: [.width: 1920, .height: 1080, .bytesPerElement: 4, .bytesPerRow: 64, .pixelFormat: kCVPixelFormatType_32BGRA]) {
            XCTAssertNil(MediaDecodeLimits.pixels(surface)?.buffer)
        }
    }

    func testPlaneOffsets() throws {
        let planar64 = try makePixelBuffer(width: 64, height: 48, format: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange)
        let planarSurface = try XCTUnwrap(CVPixelBufferGetIOSurface(planar64).map { $0.takeUnretainedValue() as IOSurface })
        let luma = BMSurfacePlaneOffset(planarSurface, 0), chroma = BMSurfacePlaneOffset(planarSurface, 1)
        XCTAssertGreaterThanOrEqual(luma, 0)
        XCTAssertGreaterThan(chroma, luma)
        XCTAssertLessThan(chroma, planarSurface.allocationSize)
        XCTAssertEqual(BMSurfacePlaneOffset(planarSurface, 7), -1)
        XCTAssertNotNil(MediaDecodeLimits.pixels(planarSurface)?.buffer)
    }

    func testFileCopyBounds() throws {
        try withTempFile(data: Data([1, 2, 3, 4])) { url in
            let file = try FileHandle(forReadingFrom: url)
            defer { try? file.close() }
            XCTAssertEqual(MDFileCopyBytes(file.fileDescriptor, 4) as Data?, Data([1, 2, 3, 4]))
            XCTAssertEqual(MDFileCopyBytes(file.fileDescriptor, 2) as Data?, Data([1, 2]))
            XCTAssertNil(MDFileCopyBytes(file.fileDescriptor, 5))
            XCTAssertNil(MDFileCopyBytes(file.fileDescriptor, 0))
            XCTAssertNil(MDFileCopyBytes(-1, 4))
        }
    }
}
