import AppKit
import XCTest
@testable import StarsUI

final class ProfileGiftBackgroundTests: XCTestCase {
    func testAppearanceChangesInvalidateExistingGiftRows() {
        let standard = GiftRowState(gifts: [], perRowCount: 3, profileCardColor: nil)
        let blue = NSColor(srgbRed: 0.19, green: 0.25, blue: 0.40, alpha: 1)
        let colored = GiftRowState(gifts: [], perRowCount: 3, profileCardColor: blue)
        let otherProfile = GiftRowState(gifts: [], perRowCount: 3, profileCardColor: .purple)

        XCTAssertNotEqual(standard, colored)
        XCTAssertNotEqual(colored, otherProfile)
        XCTAssertEqual(colored, GiftRowState(gifts: [], perRowCount: 3, profileCardColor: blue))
    }

    func testCollectibleRibbonUsesTheIOSOuterColorTransform() throws {
        let outer = NSColor(srgbRed: 58.0 / 255, green: 76.0 / 255, blue: 122.0 / 255, alpha: 1)
        let palette = GiftOptionsRowItem.Option.Badge.profileCollectibleColors(outer: outer)
        XCTAssertEqual(palette.count, 2)
        for (color, expected) in zip(palette, [[26.0, 58.0, 109.0], [46.0, 65.0, 127.0]]) {
            let rgb = try XCTUnwrap(color.usingColorSpace(.sRGB))
            XCTAssertEqual(rgb.redComponent * 255, expected[0], accuracy: 1)
            XCTAssertEqual(rgb.greenComponent * 255, expected[1], accuracy: 1)
            XCTAssertEqual(rgb.blueComponent * 255, expected[2], accuracy: 1)
        }
    }
}
