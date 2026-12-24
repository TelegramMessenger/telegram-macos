import XCTest
import IOSurface
import CoreVideo
import MediaDecodeTransport
import PlatformMediaMac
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
        let luma = MacMediaFrames.planeOffset(of: planarSurface, plane: 0), chroma = MacMediaFrames.planeOffset(of: planarSurface, plane: 1)
        XCTAssertGreaterThanOrEqual(luma, 0)
        XCTAssertGreaterThan(chroma, luma)
        XCTAssertLessThan(chroma, Int64(IOSurfaceGetAllocSize(planarSurface)))
        XCTAssertEqual(MacMediaFrames.planeOffset(of: planarSurface, plane: 7), -1)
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
        XCTAssertNotNil(MediaDecodeImages.thumbnailImage(packed))
        XCTAssertNil(MediaDecodeImages.thumbnailImage(planar))
        XCTAssertNotNil(MediaDecodePixels.webm(packed, width: 16, height: 8, bytesPerRow: 64, unpremultiply: false))
        XCTAssertNil(MediaDecodePixels.webm(packed, width: 0, height: 8, bytesPerRow: 64, unpremultiply: false))
        XCTAssertNil(MediaDecodePixels.webm(packed, width: 16, height: 8, bytesPerRow: 63, unpremultiply: false))
        XCTAssertNil(MediaDecodePixels.webm(packed, width: Int.max / 2, height: 8, bytesPerRow: Int.max, unpremultiply: false))
        XCTAssertNil(MediaDecodePixels.webm(output, width: 16, height: 8, bytesPerRow: 64, unpremultiply: false))
        XCTAssertNotNil(MacMediaImages.resampledYUV(planar, width: 16, height: 8, rotated: false))
        XCTAssertNil(MacMediaImages.resampledYUV(packed, width: 16, height: 8, rotated: false))
    }
}
