import XCTest
import PlatformServices

final class PlatformPNGTests: XCTestCase {
    func testFullStoredBlockIsFinalWithoutAnEmptyBlock() throws {
        let pixels = [UInt8](repeating: 255, count: 5461 * 3 * 4)
        let png = try XCTUnwrap(PlatformPNG.encode(width: 5461, height: 3, premultipliedRGBA: pixels))
        XCTAssertEqual(png.count, 65_603)
        XCTAssertEqual(Array(png.dropFirst(41).prefix(7)), [0x78, 1, 1, 255, 255, 0, 0])
        XCTAssertEqual(Array(png.dropLast(12).suffix(8)), [0x4C, 0xC1, 0x0A, 0xF6, 0x27, 0x9B, 0x2C, 0x95])
    }

    func testStoredBlocksCanSplitPixelsAndRows() throws {
        let pixel: [UInt8] = [64, 32, 200, 128]
        let bytes = Array(repeating: pixel, count: 16_384 * 3).flatMap { $0 }
        let png = try XCTUnwrap(PlatformPNG.encode(width: 16_384, height: 3, premultipliedRGBA: bytes))
        XCTAssertEqual(png.count, 196_694)
        XCTAssertEqual(Array(png.dropFirst(43).prefix(10)), [0, 255, 255, 0, 0, 0, 128, 64, 255, 128])
        XCTAssertEqual(Array(png.dropLast(20).suffix(11)), [1, 6, 0, 249, 255, 255, 128, 128, 64, 255, 128])
        XCTAssertEqual(Array(png.dropLast(12).suffix(8)), [0xBA, 0x88, 0x59, 0x42, 0xBA, 0x2D, 0xC7, 0xF7])
        let pixels = PlatformPixels(premultipliedRGBA: (Data([0]) + Data(bytes)).dropFirst())
        XCTAssertEqual(PlatformPNG.encode(width: 16_384, height: 3, pixels: pixels), png)
    }

    func testRejectsInvalidDimensionsAndByteCounts() {
        let pixels = PlatformPixels(premultipliedRGBA: Data(count: 4))
        for (width, height) in [(0, 1), (1, -1), (Int.max, 2), (1, Int.max), (2, 1)] {
            XCTAssertNil(PlatformPNG.encode(width: width, height: height, premultipliedRGBA: [0, 0, 0, 0]))
            XCTAssertNil(PlatformPNG.encode(width: width, height: height, pixels: pixels))
        }
    }
}
