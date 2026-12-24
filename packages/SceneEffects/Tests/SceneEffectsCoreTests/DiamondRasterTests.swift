@testable import SceneEffectsCore
import XCTest

final class DiamondRasterTests: XCTestCase {
    func testSnapshotAndMaskKeepBytesAndUseDifferentRowStrides() throws {
        let pixels = Array(UInt8(0)..<24)
        let image = try XCTUnwrap(DiamondRaster(.rgba, width: 3, height: 2, bytes: pixels))
        let mask = try XCTUnwrap(DiamondRaster(.mask, width: 3, height: 2, bytes: Array(pixels.prefix(6))))
        XCTAssertEqual(image.bytesPerRow, 12)
        XCTAssertEqual(mask.bytesPerRow, 3)
        XCTAssertEqual(image.bytes, pixels)
        XCTAssertEqual(mask.bytes, [0, 1, 2, 3, 4, 5])
    }

    func testInvalidBuffersAreRejectedBeforeUpload() {
        for format in [DiamondRaster.Format.mask, .rgba] {
            for (w, h) in [(0, 1), (1, -1), (Int.max, 2), (2, Int.max)] {
                XCTAssertNil(DiamondRaster(format, width: w, height: h, bytes: []))
            }
            for count in [6 * format.rawValue - 1, 6 * format.rawValue + 1] {
                XCTAssertNil(DiamondRaster(format, width: 3, height: 2, bytes: Array(repeating: 0, count: count)))
            }
        }
    }
}
