import CoreVideo
import MacVideoNative
import XCTest

final class MacVideoNativeTests: XCTestCase {
    private func makePixelBuffer(width: Int, height: Int, format: OSType = kCVPixelFormatType_32BGRA, surfaceBacked: Bool = true) throws -> CVPixelBuffer {
        var buffer: CVPixelBuffer?
        let attributes: CFDictionary? = surfaceBacked ? [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary : nil
        XCTAssertEqual(CVPixelBufferCreate(nil, width, height, format, attributes, &buffer), kCVReturnSuccess)
        return try XCTUnwrap(buffer)
    }

    func testPixelHelperBounds() throws {
        let packed = try makePixelBuffer(width: 16, height: 8)
        let planar = try makePixelBuffer(width: 16, height: 8, format: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange)
        let output = try makePixelBuffer(width: 16, height: 8, format: kCVPixelFormatType_4444AYpCbCr8, surfaceBacked: false)
        let row = CVPixelBufferGetBytesPerRow(packed)
        XCTAssertNotNil(MVPixelBufferCreateDataProvider(packed, row * 8))
        XCTAssertNil(MVPixelBufferCreateDataProvider(packed, 0))
        XCTAssertNil(MVPixelBufferCreateDataProvider(packed, CVPixelBufferGetDataSize(packed) + 1))
        XCTAssertNil(MVPixelBufferCreateDataProvider(planar, 16))
        XCTAssertNotNil(MVPixelBufferCreateWebM(packed, 16, 8, 64, false, false))
        XCTAssertNil(MVPixelBufferCreateWebM(packed, 0, 8, 64, false, false))
        XCTAssertNil(MVPixelBufferCreateWebM(packed, 16, 8, 63, false, false))
        XCTAssertNil(MVPixelBufferCreateWebM(packed, Int.max / 2, 8, Int.max, false, false))
        XCTAssertNil(MVPixelBufferCreateWebM(output, 16, 8, 64, false, false))
        XCTAssertTrue(MVPixelBufferResampleYUV(planar, output, 0, false, 128 * 1024 * 1024))
        XCTAssertFalse(MVPixelBufferResampleYUV(packed, output, 0, false, 128 * 1024 * 1024))
        XCTAssertFalse(MVPixelBufferResampleYUV(planar, planar, 0, false, 128 * 1024 * 1024))
        XCTAssertFalse(MVPixelBufferResampleYUV(planar, output, 0, false, 64))
    }
}
