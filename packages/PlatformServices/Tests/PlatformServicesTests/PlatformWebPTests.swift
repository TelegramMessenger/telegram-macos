import Foundation
import XCTest
@testable import PlatformServices

final class PlatformWebPTests: XCTestCase {
    private func pixels(_ width: Int, _ height: Int) -> PlatformPixels {
        let bytes = (0 ..< width * height).flatMap { index -> [UInt8] in
            let alpha = index % 4 * 85, red = index * 7 % (alpha + 1), green = index * 5 % (alpha + 1)
            return [UInt8(red), UInt8(green), UInt8(alpha / 4), UInt8(alpha)]
        }
        return PlatformPixels(premultipliedRGBA: Data(bytes))
    }

    func testSizeAlphaAndQualityReachTheFile() throws {
        let pixels = pixels(300, 2), file = try XCTUnwrap(PlatformWebP.encode(width: 300, height: 2, pixels: pixels, quality: 90))
        XCTAssertEqual(file[8 ..< 30], Data("WEBPVP8X".utf8) + Data([10, 0, 0, 0, 0x10, 0, 0, 0, 43, 1, 0, 1, 0, 0]))
        let small = try XCTUnwrap(PlatformWebP.encode(width: 300, height: 2, pixels: pixels, quality: 5))
        XCTAssertLessThan(small.count, file.count)
        let image = try XCTUnwrap(PlatformImage(width: 300, height: 2, pixels: pixels))
        XCTAssertEqual(PlatformWebP.encode(image, quality: 90), file)
    }

    func testRefusesPicturesItCannotWrite() {
        let pixels = pixels(4, 4), short = PlatformPixels(premultipliedRGBA: pixels.premultipliedRGBA.dropLast())
        let foreign = PlatformPixels(premultipliedRGBA: pixels.premultipliedRGBA, colorSpace: .displayP3)
        for quality in [-1, 100.5, .nan, .infinity] { XCTAssertNil(PlatformWebP.encode(width: 4, height: 4, pixels: pixels, quality: quality)) }
        for (width, height) in [(0, 4), (4, 0), (-4, -4), (4, 5), (16384, 1), (.max, .max), (.max, 4)] {
            XCTAssertNil(PlatformWebP.encode(width: width, height: height, pixels: pixels, quality: 90))
        }
        XCTAssertNil(PlatformWebP.encode(width: 4, height: 4, pixels: short, quality: 90))
        XCTAssertNil(PlatformWebP.encode(width: 4, height: 4, pixels: foreign, quality: 90))
        XCTAssertNil(PlatformWebP.encode(width: 16383, height: 16383, pixels: pixels, quality: 90))
        XCTAssertNotNil(PlatformWebP.encode(width: 4, height: 4, pixels: pixels, quality: 0))
    }
}
