import ColorPalette
import Colors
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

    func testAResetWhileTheThemeFollowsTheSystemShowsTheChosenNightTheme() {
        let night = AutoNightThemePreferences(schedule: nil, theme: DefaultTheme(local: .dark, cloud: nil), systemBased: true)
        let reset = ThemePaletteSettings.defaultTheme.following(night, systemIsDark: true).withUpdatedAccentColor(PaletteAccentColor(PlatformColor(0xff5500))).resettingToDefaults()

        for dark in [false, true] {
            let shown = reset.following(night, systemIsDark: dark)
            XCTAssertEqual(shown.palette.parent, dark ? .dark : .dayClassic)
            XCTAssertEqual(shown.following(night, systemIsDark: dark), shown)
        }
        for schedule in [nil, AutoNightSchedule.sunrise(latitude: 0, longitude: 0, localizedGeo: nil)] {
            XCTAssertEqual(reset.following(AutoNightThemePreferences(schedule: schedule, theme: night.theme, systemBased: false), systemIsDark: true), reset)
        }
    }
}
