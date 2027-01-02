import XCTest
@testable import PlatformServices

final class PlatformPNGTests: XCTestCase {
    func testSizeAndStraightPixelsReachTheFile() throws {
        let pixels: [UInt8] = [64, 32, 200, 128, 9, 9, 9, 0, 10, 20, 30, 255]
        let slice = PlatformPixels(premultipliedRGBA: (Data([0]) + Data(pixels)).dropFirst())
        let stored = try XCTUnwrap(PlatformPNG.encode(width: 3, height: 1, pixels: slice, compressed: false))
        XCTAssertEqual(stored[16 ..< 24], Data([0, 0, 0, 3, 0, 0, 0, 1]))
        XCTAssertNotNil(stored.range(of: Data([0, 128, 64, 255, 128, 0, 0, 0, 0, 10, 20, 30, 255])))
        XCTAssertEqual(PlatformPNG.encode(width: 3, height: 1, pixels: slice), PlatformPNG.encode(width: 3, height: 1, premultipliedRGBA: pixels))
    }

    func testOnlyACompressedPictureIsSmall() throws {
        let flat = [UInt8](repeating: 255, count: 512 * 512 * 4), pixels = PlatformPixels(premultipliedRGBA: Data(flat))
        XCTAssertLessThan(try XCTUnwrap(PlatformPNG.encode(width: 512, height: 512, premultipliedRGBA: flat)).count, flat.count / 300)
        XCTAssertLessThan(try XCTUnwrap(PlatformPNG.encode(width: 512, height: 512, pixels: pixels)).count, flat.count / 300)
        XCTAssertGreaterThan(try XCTUnwrap(PlatformPNG.encode(width: 512, height: 512, pixels: pixels, compressed: false)).count, flat.count)
    }

    func testRejectsInvalidDimensionsAndByteCounts() {
        let pixels = PlatformPixels(premultipliedRGBA: Data(count: 4))
        for (width, height) in [(0, 1), (1, -1), (Int.max, 2), (1, Int.max), (2, 1)] {
            XCTAssertNil(PlatformPNG.encode(width: width, height: height, premultipliedRGBA: [0, 0, 0, 0]))
            XCTAssertNil(PlatformPNG.encode(width: width, height: height, pixels: pixels))
        }
    }
}
