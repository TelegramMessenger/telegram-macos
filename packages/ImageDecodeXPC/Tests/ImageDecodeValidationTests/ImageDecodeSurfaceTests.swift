import ImageDecodeValidation
import XCTest

final class ImageDecodeSurfaceTests: XCTestCase {
    private func accepts(width: Int = 8, height: Int = 4, format: UInt32 = 0x42475241,
                         stride: Int = 4, planes: Int = 0, row: Int = 32, allocated: Int = 128) -> Bool {
        ImageDecodeLimits.validSurface(width: width, height: height, pixelFormat: format, bytesPerElement: stride,
                                       planeCount: planes, rowBytes: row, allocationSize: allocated)
    }

    func testPackedAndPaddedBGRA() {
        XCTAssertTrue(accepts())
        XCTAssertTrue(accepts(row: 64, allocated: 4096))
        XCTAssertTrue(accepts(row: 32 + 4096, allocated: (32 + 4096) * 4))
        XCTAssertFalse(accepts(row: 32 + 4100, allocated: (32 + 4100) * 4))
        XCTAssertFalse(accepts(row: 31))
        XCTAssertFalse(accepts(row: 33, allocated: 4096))
        XCTAssertFalse(accepts(allocated: 127))
        XCTAssertFalse(accepts(format: 0x52474241))
        XCTAssertFalse(accepts(stride: 8))
        XCTAssertFalse(accepts(planes: 1))
    }

    func testDimensionsAndAllocationCeiling() {
        let limit = ImageDecodeLimits.maximumOutputBytes
        XCTAssertTrue(accepts(width: 4096, height: 4096, row: 16384, allocated: limit))
        XCTAssertFalse(accepts(width: 4096, height: 4097, row: 16384, allocated: limit))
        XCTAssertFalse(accepts(allocated: limit + 1))
        XCTAssertFalse(accepts(width: 0))
        XCTAssertFalse(accepts(height: -1))
        XCTAssertFalse(accepts(width: .max, height: .max, row: .max, allocated: .max))
        XCTAssertFalse(accepts(row: .max, allocated: .max))
    }

    func testOnlyOnePixelSourceCanTravelInAReply() {
        let limit = ImageDecodeLimits.maximumOutputBytes
        XCTAssertTrue(ImageDecodeLimits.validReplyPayload(byteCount: 0, hasSurface: false))
        XCTAssertTrue(ImageDecodeLimits.validReplyPayload(byteCount: 0, hasSurface: true))
        XCTAssertTrue(ImageDecodeLimits.validReplyPayload(byteCount: limit, hasSurface: false))
        XCTAssertFalse(ImageDecodeLimits.validReplyPayload(byteCount: 1, hasSurface: true))
        XCTAssertFalse(ImageDecodeLimits.validReplyPayload(byteCount: limit + 1, hasSurface: false))
        XCTAssertFalse(ImageDecodeLimits.validReplyPayload(byteCount: -1, hasSurface: false))
    }
}
