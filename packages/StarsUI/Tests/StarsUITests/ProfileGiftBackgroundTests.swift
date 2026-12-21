import AppKit
import XCTest
import UniqueGiftBackground
import TelegramTheme
@testable import StarsUI

final class ProfileGiftBackgroundTests: XCTestCase {
    override class func setUp() {
        super.setUp()
        EnglishCatalog.install()
    }

    func testCollectibleRibbonUsesTheIOSOuterColorTransform() throws {
        let outer = NSColor(srgbRed: 58.0 / 255, green: 76.0 / 255, blue: 122.0 / 255, alpha: 1)
        let palette = GiftRibbonPalette.collectible(outer: outer)
        XCTAssertEqual(palette.count, 2)
        for (color, expected) in zip(palette, [[26.0, 58.0, 109.0], [46.0, 65.0, 127.0]]) {
            let rgb = try XCTUnwrap(color.usingColorSpace(.sRGB))
            XCTAssertEqual(rgb.redComponent * 255, expected[0], accuracy: 1)
            XCTAssertEqual(rgb.greenComponent * 255, expected[1], accuracy: 1)
            XCTAssertEqual(rgb.blueComponent * 255, expected[2], accuracy: 1)
        }
    }
}
