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
}
#endif
