import XCTest
import TelegramCore
@testable import QrStudioUI

final class QrStudioThemeTests: XCTestCase {
    private func theme(_ id: String, _ rgb: [UInt32]) -> QrStudioTheme {
        return QrStudioTheme(id: id, wallpaper: .color(rgb.first ?? 0), colors: rgb.map { QrStudioColor(rgb: $0) })
    }

    func testSelectingAThemeShowsIt() {
        var look = QrStudioLook()
        let classic = self.theme("🏠", [0xd6e4ef, 0x9fc2dd])
        look.themes = [classic]
        look.themeId = classic.id
        XCTAssertEqual(look.kind, .color)
        XCTAssertEqual(look.backdrop, .theme(classic))
    }

    func testUnknownThemeFallsBackToThePalette() {
        var look = QrStudioLook()
        look.themeId = "🦄"
        XCTAssertEqual(look.backdrop, .color(look.palette))
    }

    func testBrightWallpaperUsesDarkInk() {
        let light = self.theme("a", [0xd6e4ef, 0xbcd7ea])
        XCTAssertLessThan(light.ink.luminance, 0.4)
    }
}
