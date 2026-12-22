import AppKit
import XCTest
@testable import PlatformMac

final class MacBitmapTests: XCTestCase {
    func testPixelOrderAndNativeReuse() throws {
        let data = Data([255, 0, 0, 255, 0, 0, 128, 128, 0, 255, 0, 255, 0, 0, 0, 0])
        let pixels = try XCTUnwrap(PlatformPixels(width: 2, height: 2, premultipliedSRGBA8: data))
        let image = try XCTUnwrap(pixels.nativeBitmap)
        let bitmap = MacBitmap(image)
        XCTAssertTrue(bitmap.nativeBitmap === image)
        XCTAssertEqual(bitmap.pixels(), pixels)
    }

    func testGlassColorKeepsAlphaAndGray() throws {
        let gray = CGColor(gray: 0.5, alpha: 0.25)
        let color = try XCTUnwrap(PlatformGlassColor(gray))
        XCTAssertEqual(color.cgColor.alpha, 0.25, accuracy: 0.001)
        XCTAssertEqual(color.red, color.green, accuracy: 0.001)
        XCTAssertEqual(color.green, color.blue, accuracy: 0.001)
    }
}
