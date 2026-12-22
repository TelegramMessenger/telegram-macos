import Foundation
import PlatformServices
import XCTest

final class PlatformBitmapTests: XCTestCase {
    func testPixelStorageRequiresExactDimensions() throws {
        let data = Data([128, 0, 0, 128])
        let pixel = try XCTUnwrap(PlatformPixels(width: 1, height: 1, premultipliedSRGBA8: data))
        XCTAssertEqual(pixel.pixels()?.premultipliedSRGBA8, data)
        XCTAssertNil(PlatformPixels(width: 0, height: 1, premultipliedSRGBA8: Data()))
        XCTAssertNil(PlatformPixels(width: 1, height: -1, premultipliedSRGBA8: data))
        XCTAssertNil(PlatformPixels(width: Int.max, height: 2, premultipliedSRGBA8: data))
        XCTAssertNil(PlatformPixels(width: 2, height: 1, premultipliedSRGBA8: data))
    }
}
