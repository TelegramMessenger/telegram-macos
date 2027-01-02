import Foundation
import PlatformServices
import XCTest

final class PixelAverageTests: XCTestCase {
    func testRoundingIsAskedFor() {
        for (rounded, expected) in [(false, [0, 1, 254, 7]), (true, [1, 2, 255, 7])] as [(Bool, [UInt8])] {
            XCTAssertEqual(PlatformPixels.averaged([0, 1, 254, 7, 1, 2, 255, 7], from: (width: 1, height: 2), to: (width: 1, height: 1), rounded: rounded), expected)
        }
    }

    func testAnImageOfAnotherSizeIsTheAverageOfItsCells() throws {
        let bytes = (0 ..< 4 * 2 * 4).map { UInt8($0 * 37 % 256) }
        let image = try XCTUnwrap(PlatformImage(width: 4, height: 2, pixels: PlatformPixels(premultipliedRGBA: (Data([0, 0]) + Data(bytes)).dropFirst(2))))
        let pixels = try XCTUnwrap(image.pixels(width: 2, height: 1))
        XCTAssertEqual([UInt8](pixels.premultipliedRGBA), (0 ..< 8).map { index in
            let corner = index / 4 * 8 + index % 4
            return UInt8([0, 4, 16, 20].reduce(0) { $0 + Int(bytes[corner + $1]) } / 4)
        })
    }
}
