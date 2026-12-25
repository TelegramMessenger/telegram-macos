#if !canImport(CoreGraphics)
import Colors
import Foundation
import LoomCore
import PlatformServices
import XCTest

final class LoomPictureImageTests: XCTestCase {
    private let platform = Platform.headless()

    private func picture() throws -> LoomPixelImage {
        try XCTUnwrap(LoomPixelImage(width: 2, height: 1, bytesPerRow: 12, pixels: [200, 100, 50, 255, 40, 20, 10, 128, 9, 9, 9, 9]))
    }

    private func sameInRGBA() throws -> AnyObject {
        let pixels = PlatformPixels(premultipliedRGBA: Data([50, 100, 200, 255, 10, 20, 40, 128]))
        return try XCTUnwrap(PlatformImage(width: 2, height: 1, pixels: pixels)).storage.identity
    }

    func testThePlatformConvertsALoomPicture() throws {
        let native = try picture(), same = try sameInRGBA()
        XCTAssertEqual(platform.image(native)?.pixels, platform.image(same)?.pixels)
        XCTAssertEqual(try XCTUnwrap(platform.pngData(native)), platform.pngData(same))
        XCTAssertEqual(try XCTUnwrap(platform.tiffData(native)), platform.tiffData(same))
        XCTAssertEqual(try XCTUnwrap(platform.jpegData(native, quality: 0.8)), platform.jpegData(same, quality: 0.8))
        XCTAssertEqual(try XCTUnwrap(platform.jpegData(native, quality: 0.8, preservingColorProfile: true)), platform.jpegData(same, quality: 0.8, preservingColorProfile: true))
        XCTAssertEqual(try XCTUnwrap(platform.jpegData(native, quality: 0.8, maximumPixelSize: 1)), platform.jpegData(same, quality: 0.8, maximumPixelSize: 1))
        XCTAssertEqual(try XCTUnwrap(platform.imageData(native, typeIdentifier: "public.png")), platform.pngData(same))
        XCTAssertEqual(try XCTUnwrap(platform.averageColor(of: native, in: .sRGB)), platform.averageColor(of: same, in: .sRGB))
    }

    func testEveryPixelKeepsItsColorThereAndBack() throws {
        let width = 3, height = 4
        for (padding, tail) in [(0, 0), (0, 5), (1, 0), (4, 0), (12, 3)] {
            let row = width * 4 + padding, bytes = (0 ..< row * height + tail).map { UInt8($0 * 37 % 251) }
            let picture = try XCTUnwrap(LoomPixelImage(width: width, height: height, bytesPerRow: row, pixels: bytes))
            var bgra: [UInt8] = [], rgba: [UInt8] = []
            for pixel in 0 ..< width * height {
                let start = pixel / width * row + pixel % width * 4
                bgra += bytes[start ..< start + 4]
                rgba += [2, 1, 0, 3].map { bytes[start + $0] }
            }
            let native = PlatformImage(picture)
            XCTAssertEqual([native.width, native.height], [width, height])
            XCTAssertEqual(native.pixels, PlatformPixels(premultipliedRGBA: Data(rgba)), "\(padding) \(tail)")
            let back = try XCTUnwrap(native.cgImage)
            XCTAssertEqual([back.width, back.height, back.bytesPerRow], [width, height, width * 4])
            XCTAssertEqual(back.pixels, bgra, "\(padding) \(tail)")
        }
    }

    func testAPictureWithoutPixelsIsNotMade() {
        for (width, height) in [(0, 2), (2, 0), (0, 0)] {
            XCTAssertNil(LoomPixelImage(width: width, height: height, bytesPerRow: 8, pixels: [UInt8](repeating: 0, count: 16)))
            XCTAssertNil(PlatformImage(width: width, height: height, storage: PlatformImage.empty.storage).cgImage)
        }
    }
}
#endif
