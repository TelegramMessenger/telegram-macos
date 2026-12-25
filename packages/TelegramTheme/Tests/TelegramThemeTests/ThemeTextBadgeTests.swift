import Colors
#if canImport(AppKit)
import AppKit
#endif
import LoomCore
import LoomUI
import XCTest
@testable import TelegramTheme

final class ThemeTextBadgeTests: XCTestCase {
    #if !os(macOS)
    override func setUp() {
        LoomPictureBackends.current = ThemeInkBackend()
    }

    override func tearDown() {
        LoomPictureBackends.current = nil
    }
    #endif

    func testLabelsDetermineTheBitmapSizeAndKeepTheRimOutside() {
        var palette = LoomTheme.light
        palette.colors["badgeFill"] = PlatformColor(0x0000ff).cgColor
        palette.colors["badgeInk"] = PlatformColor(0xff0000).cgColor
        palette.colors["badgeRim"] = PlatformColor.black.cgColor
        for scale: CGFloat in [1, 2] {
            #if canImport(AppKit)
            let space = CGColorSpaceCreateDeviceRGB()
            #else
            let space = deviceColorSpace
            #endif
            let badge = TelegramThemeInk.badge
            let fresh = badge.image(state: ["label": .string("NEW")], theme: palette, scale: scale, space: space)
            let longer = badge.image(state: ["label": .string("NOUVEAU")], theme: palette, scale: scale, space: space)
            XCTAssertEqual(fresh.height, Int(17 * scale))
            XCTAssertGreaterThan(longer.width, fresh.width)
            let warning = badge.image(state: ["label": .string("SCAM"), "kind": .string("warning")], theme: palette, scale: scale, space: space)
            XCTAssertEqual(warning.height, Int(16 * scale))
            for size in [7.0, 9.5, 11.0] {
                func live(_ rim: Bool) -> LoomPixelImage {
                    badge.image(state: ["kind": .string("live"), "fontSize": .double(size), "rim": .bool(rim)], theme: palette, scale: scale, space: space)
                }
                let plain = live(false)
                let ring = live(true)
                XCTAssertEqual(ring.width - plain.width, Int(4 * scale))
                XCTAssertEqual(ring.height - plain.height, Int(4 * scale))
            }
        }
    }
}
