import AppKit
import ColorPalette
import LoomCompiler
import LoomCore
import LoomUI
@testable import TelegramTheme
import TelegramIconsTheme
import Colors; import FoundationUtils
import ThemeSettings
import XCTest

extension SkinIconsTests {
    func testIconsAreMadeInTheIconColorSpace() throws {
        let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.displayP3))
        setIconColorSpace(space)
        defer { setIconColorSpace(nil) }
        ThemeIconRoles.apply([:], icons: try set(["composeNewChat": square]))
        for icons in [generateIcons(from: dayClassicPalette, bubbled: false), generateBundledIcons(from: dayClassicPalette, bubbled: false)] {
            XCTAssertEqual(icons[.composeNewChat].colorSpace, space)
        }
    }
}
