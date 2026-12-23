import ColorPalette
import TelegramTheme
import ThemeSettings
import XCTest
@testable import SettingsUI

final class ThemeResetTests: XCTestCase {
    func testResetReplacesTheColorsOfAThemeFile() throws {
        let custom = try XCTUnwrap(importPalette(contents: "name = Mine\nparent = \(TelegramBuiltinTheme.dayClassic.rawValue)\nbackground = #ff00ff"))
        let reset = ThemePaletteSettings.defaultTheme.selectingLocalPalette(custom).resettingToDefaults()

        XCTAssertEqual(reset.palette.name, dayClassicPalette.name)
        XCTAssertEqual(reset.palette.background.hexString, dayClassicPalette.background.hexString)
    }

    func testResetKeepsADarkThemeFileWithoutAParentDark() throws {
        let custom = try XCTUnwrap(importPalette(contents: "name = Mine\nisDark = 1"))
        let reset = ThemePaletteSettings.defaultTheme.selectingLocalPalette(custom).resettingToDefaults()

        XCTAssertEqual(reset.palette.name, nightAccentPalette.name)
    }
}
