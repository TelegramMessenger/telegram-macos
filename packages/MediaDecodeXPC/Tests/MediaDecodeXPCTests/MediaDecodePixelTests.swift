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
            XCTAssertNil(MediaDecodeLimits.pixelBuffer(surface))
        }
    }

    func testPlaneOffsets() throws {
        let planar64 = try makePixelBuffer(width: 64, height: 48, format: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange)
        let planarSurface = try XCTUnwrap(CVPixelBufferGetIOSurface(planar64)?.takeUnretainedValue())
        let luma = MDSurfacePlaneOffset(planarSurface, 0), chroma = MDSurfacePlaneOffset(planarSurface, 1)
        XCTAssertGreaterThanOrEqual(luma, 0)
        XCTAssertGreaterThan(chroma, luma)
        XCTAssertLessThan(chroma, Int64(IOSurfaceGetAllocSize(planarSurface)))
        XCTAssertEqual(MDSurfacePlaneOffset(planarSurface, 7), -1)
        XCTAssertNotNil(MediaDecodeLimits.pixelBuffer(planarSurface))
    }

    func testFileCopyAndPixelHelperBounds() throws {
        try withTempFile(data: Data([1, 2, 3, 4])) { url in
            let file = try FileHandle(forReadingFrom: url)
            defer { try? file.close() }
            XCTAssertEqual(MDFileCopyBytes(file.fileDescriptor, 4) as Data?, Data([1, 2, 3, 4]))
            XCTAssertEqual(MDFileCopyBytes(file.fileDescriptor, 2) as Data?, Data([1, 2]))
            XCTAssertNil(MDFileCopyBytes(file.fileDescriptor, 5))
            XCTAssertNil(MDFileCopyBytes(file.fileDescriptor, 0))
            XCTAssertNil(MDFileCopyBytes(-1, 4))
        }

        let packed = try makePixelBuffer(width: 16, height: 8)
        let planar = try makePixelBuffer(width: 16, height: 8, format: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange)
        let output = try makePixelBuffer(width: 16, height: 8, format: kCVPixelFormatType_4444AYpCbCr8, surfaceBacked: false)
        let row = CVPixelBufferGetBytesPerRow(packed)
        XCTAssertNotNil(MDPixelBufferCreateDataProvider(packed, row * 8))
        XCTAssertNil(MDPixelBufferCreateDataProvider(packed, 0))
        XCTAssertNil(MDPixelBufferCreateDataProvider(packed, CVPixelBufferGetDataSize(packed) + 1))
        XCTAssertNil(MDPixelBufferCreateDataProvider(planar, 16))
        XCTAssertNotNil(MDPixelBufferCreateWebM(packed, 16, 8, 64, false, false))
        XCTAssertNil(MDPixelBufferCreateWebM(packed, 0, 8, 64, false, false))
        XCTAssertNil(MDPixelBufferCreateWebM(packed, 16, 8, 63, false, false))
        XCTAssertNil(MDPixelBufferCreateWebM(packed, Int.max / 2, 8, Int.max, false, false))
        XCTAssertNil(MDPixelBufferCreateWebM(output, 16, 8, 64, false, false))
        XCTAssertTrue(MDPixelBufferResampleYUV(planar, output, 0, false, MediaDecodeLimits.maximumSurfaceBytes))
        XCTAssertFalse(MDPixelBufferResampleYUV(packed, output, 0, false, MediaDecodeLimits.maximumSurfaceBytes))
        XCTAssertFalse(MDPixelBufferResampleYUV(planar, planar, 0, false, MediaDecodeLimits.maximumSurfaceBytes))
        XCTAssertFalse(MDPixelBufferResampleYUV(planar, output, 0, false, 64))
    }
}
